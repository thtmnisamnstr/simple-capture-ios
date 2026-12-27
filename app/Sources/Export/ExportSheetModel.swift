import EngineFFI
import Foundation
import Observation
import UIKit

/// Where a finished export goes. `folder` is the DEBUG `-scExportTo tmp` route used by UI tests.
enum ExportDestination: Hashable, Sendable {
    case photos
    case files
    /// Kept in the device's Exports folder for the Mac to copy (ADR-059).
    case mac(URL)
    case folder(URL)
}

/// The export sheet's state and actions (docs/PLAN.md D.8 "Export", M6.3, M6.4). It reads the
/// engine's options and estimate, remembers nothing itself (Rust's export store keeps the last
/// settings per format and the named presets), and drives one export: `start_export`, the
/// writer for the kind, the scene rules of D.6, then the destination.
@MainActor
@Observable
final class ExportSheetModel {
    enum Phase: Equatable {
        case loading
        case choosing
        case exporting
        /// Adding the file to Photos.
        case saving
        /// The file is ready; the Files picker is up (or can be opened again).
        case awaitingFiles(URL)
        case finished(String)
        case failed(String)
    }

    /// Everything outside the model, so tests can stand in for the system.
    struct Services {
        typealias MakeWriter =
            @MainActor (
                _ source: any ExportFrameSource, _ url: URL, _ loop: GifRepeat, _ audioBitrate: Int,
                _ progress: @escaping @Sendable (ExportWriteProgress) -> Void,
                _ completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
            ) -> any ExportWriting

        /// Where files are written before they reach their destination.
        var exportsDir: URL
        /// The device's kept Exports folder, for the Mac destination (ADR-059).
        var keptExportsDir: URL?
        var freeBytes: @MainActor (URL) -> Int64 = { (try? ExportSpaceCheck.availableBytes(at: $0)) ?? 0 }
        var saveToPhotos: @MainActor (URL) async throws -> Void = {
            try await PhotosExportDestination.save($0)
        }
        var makeWriter: MakeWriter = { source, url, loop, audio, progress, completion in
            ExportWriters.make(
                source: source, outputURL: url, gifLoop: loop, audioBitrate: audio, progress: progress,
                completion: completion)
        }
        var setIdleTimerDisabled: @MainActor (Bool) -> Void = { _ in }
        var estimateDelay: Duration = .milliseconds(150)
    }

    let backend: any ExportBackend
    private let services: Services

    /// The part of the timeline marked in the editor (desktop ADR-112); nil when none is.
    let range: TimeSpanNs?
    /// Exports only `range`.
    var onlyRange = false {
        didSet { if onlyRange != oldValue { settingsChanged() } }
    }
    private var part: TimeSpanNs? { onlyRange ? range : nil }

    /// The finished file when it was kept in Exports (so it can be shared at once).
    private(set) var keptURL: URL?
    /// The finished files while they can be shared: the kept one, or the copies behind a Photos
    /// save, which go when the sheet closes.
    var shareURLs: [URL] {
        guard case .finished = phase else { return [] }
        return keptURL.map { [$0] } ?? made
    }
    /// What this version can't export from the project (desktop ADR-103).
    var newer: String? { options?.newer }

    /// The device's kept Exports folder (the Mac destination), when the screen has one.
    var keptExportsDir: URL? { services.keptExportsDir }

    /// The picture that stands for the video, for the sheet to show.
    private(set) var cover: UIImage?

    private(set) var phase: Phase = .loading
    private(set) var options: ExportOptions?
    var settings: ExportSettings = ExportChoices.defaults(for: .mp4)
    private(set) var estimate: ExportEstimate?
    private(set) var estimateError: String?
    /// A note under the form: not enough space, the export was canceled, a preset problem.
    var notice: String?
    var destination: ExportDestination = .photos
    /// The screen, the camera and each sound as files of their own (desktop ADR-125).
    var separate: Bool { settings.separate && !isGif }
    /// Where the export goes: a folder of files can't go to Photos or Exports.
    var target: ExportDestination {
        switch destination {
        case .photos, .mac: separate ? .files : destination
        case .files, .folder: destination
        }
    }
    var presetName = ""

    /// Exporting: 0…1, the time left, and "Finishing…" once every frame is written.
    private(set) var fraction: Double = 0
    private(set) var etaSeconds: Double?
    private(set) var restarts = 0
    /// Typed custom size, kept in step with the frame's aspect ratio.
    private(set) var customWidth = 0
    private(set) var customHeight = 0

    private var estimateTask: Task<Void, Never>?
    private var estimateSerial = 0
    private var estimatedFor: Asked?

    private struct Asked: Equatable {
        var settings: ExportSettings
        var part: TimeSpanNs?
    }

    private var asked: Asked { Asked(settings: settings, part: part) }
    private var writer: (any ExportWriting)?
    private var outputURL: URL?
    private var source: (any ExportFrameSource)?
    private var coverURL: URL?
    /// What an export made: the video, and its cover when that is saved too.
    var made: [URL] { [outputURL, coverURL].compactMap(\.self) }
    private var cancelRequested = false
    private var active = true
    private var startedAt: Date?

    init(
        backend: any ExportBackend, services: Services, destination: ExportDestination = .photos,
        range: TimeSpanNs? = nil
    ) {
        self.backend = backend
        self.range = range
        self.services = services
        self.destination = destination
    }

    // MARK: Derived

    var presets: [NamedSettings] { options?.store.presets ?? [] }
    var recordingFPS: Int { options?.recording_fps ?? 30 }
    var isGif: Bool { settings.format == .gif }
    var fpsChoices: [Int] { ExportChoices.fpsChoices(format: settings.format, recordingFPS: recordingFPS) }
    var sizeOptions: [ExportChoices.SizeOption] {
        ExportChoices.sizeOptions(
            format: settings.format, reference: ownFrame == nil ? options?.reference : nil,
            current: settings.size)
    }
    var sizeKey: String { ExportChoices.sizeKey(settings.size) }
    var places: [ExportPlace] { ExportChoices.places(options) }
    var place: ExportPlace? { places.first { $0.id == settings.made_for } }
    /// A frame shape that this export has and the project hasn't.
    var ownFrame: Aspect? {
        guard let own = settings.frame, !settings.separate, own != frameAspect ?? .original else {
            return nil
        }
        return own
    }
    /// Exports for your devices hold videos only.
    var canSaveCover: Bool {
        if case .mac = target { return false }
        return !isGif && !separate
    }
    var isFinishing: Bool { phase == .exporting && fraction >= 1 }

    /// The estimate matches what is on screen.
    var estimateIsCurrent: Bool { estimate != nil && estimatedFor == asked }

    var blocker: String? {
        guard let estimate else { return nil }
        return ExportChoices.blocker(settings, estimate: estimate)
    }

    var canStart: Bool { phase == .choosing && estimateIsCurrent && blocker == nil }

    var isExporting: Bool {
        switch phase {
        case .exporting, .saving: true
        default: false
        }
    }

    var progressLine: String {
        ExportChoices.progressLine(fraction: fraction, etaSeconds: etaSeconds, finishing: isFinishing)
    }

    private var ratio: Double {
        let own = (ownFrame?.rawValue ?? "").split(separator: ":").compactMap { Double($0) }
        if own.count == 2 { return own[0] / own[1] }
        guard let r = options?.ratio, r.count == 2, r[1] > 0 else { return 16.0 / 9.0 }
        return Double(r[0]) / Double(r[1])
    }

    // MARK: Loading and estimating

    func load() async {
        phase = .loading
        do {
            let opts = try await backend.loadOptions()
            options = opts
            settings = coerced(ExportChoices.initialSettings(store: opts.store))
            phase = .choosing
            await refreshEstimate()
        } catch {
            phase = .failed("The export options could not be read: \(EngineErrorText.of(error))")
        }
    }

    /// The frame's shape now, from the export options (nil when it is the original shape).
    var frameAspect: Aspect? { options.flatMap { ExportChoices.aspect(ofRatio: $0.ratio) } }

    /// After the frame changed in the editor: new options (sizes, ratio), same choices.
    func reloadOptions() async {
        guard let opts = try? await backend.loadOptions() else { return }
        options = opts
        settingsChanged()
    }

    /// Call after any change to `settings`; the estimate follows after a short pause.
    func settingsChanged() {
        let fixed = coerced(settings)
        if fixed != settings { settings = fixed }
        estimateTask?.cancel()
        let delay = services.estimateDelay
        estimateTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.refreshEstimate()
        }
    }

    func refreshEstimate() async {
        estimateSerial += 1
        let serial = estimateSerial
        let asked = asked
        do {
            let e = try await backend.estimate(asked.settings, range: asked.part)
            guard serial == estimateSerial else { return }
            estimate = e
            estimatedFor = asked
            estimateError = nil
            if !ExportChoices.isCustomSize(asked.settings.size) {
                customWidth = e.canvas.w
                customHeight = e.canvas.h
            }
        } catch {
            guard serial == estimateSerial else { return }
            estimate = nil
            estimatedFor = nil
            estimateError = EngineErrorText.of(error)
        }
    }

    /// Frame rate within the recording's, inside the whitelist.
    private func coerced(_ s: ExportSettings) -> ExportSettings {
        var out = ExportChoices.phoneSettings(s)
        out.fps = ExportChoices.effectiveFPS(out.fps, format: out.format, recordingFPS: recordingFPS)
        return out
    }

    // MARK: Choices

    func setFormat(_ format: ExportFormat) {
        guard format != settings.format else { return }
        let store = options?.store ?? ExportStore()
        settings = coerced(ExportChoices.settings(for: format, store: store))
        settingsChanged()
    }

    func setSizeKey(_ key: String) {
        guard key != sizeKey else { return }
        let width = customWidth > 0 ? customWidth : (estimate?.canvas.w ?? 1280)
        settings.size = ExportChoices.size(forKey: key, customWidth: width)
        if key == "custom" {
            customWidth = width
            customHeight = Int((Double(width) / ratio).rounded())
        } else {
            settings.upscale = false
        }
        settingsChanged()
    }

    func setCustomWidth(_ w: Int) {
        guard w > 0 else { return }
        customWidth = w
        customHeight = Int((Double(w) / ratio).rounded())
        settings.size = .width(w)
        settingsChanged()
    }

    func setCustomHeight(_ h: Int) {
        guard h > 0 else { return }
        customHeight = h
        customWidth = Int((Double(h) * ratio).rounded())
        settings.size = .height(h)
        settingsChanged()
    }

    func setQualityTier(_ tier: ExportChoices.QualityTier) {
        guard ExportChoices.tier(of: settings.quality) != tier else { return }
        settings.quality = ExportChoices.quality(for: tier)
        settingsChanged()
    }

    /// The settings of a place; nil keeps them as they are, for no place.
    func use(_ place: ExportPlace?) {
        var s = place?.settings ?? settings
        s.name = settings.name
        s.cover_file = settings.cover_file
        if place == nil {
            s.made_for = nil
            s.frame = nil
        }
        settings = coerced(s)
        settingsChanged()
    }

    func loadCover() async {
        guard let url = try? await backend.cover() else { return }
        let image = await Task.detached { EditorMediaLoader.decodeImage(at: url) }.value
        if !Task.isCancelled { cover = image }
    }

    // MARK: Presets (M6.4)

    func applyPreset(named name: String) {
        guard let p = presets.first(where: { $0.name == name }) else { return }
        settings = coerced(p.settings)
        notice = nil
        settingsChanged()
    }

    func savePreset() async {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let store = try await backend.savePreset(name: name, settings: settings)
            options?.store = store
            presetName = ""
            notice = "Saved the preset “\(name)”."
        } catch {
            notice = "The preset could not be saved: \(EngineErrorText.of(error))"
        }
    }

    func deletePreset(named name: String) async {
        do {
            let store = try await backend.deletePreset(name: name)
            options?.store = store
            notice = "Deleted the preset “\(name)”."
        } catch {
            notice = "The preset could not be deleted: \(EngineErrorText.of(error))"
        }
    }

    // MARK: Exporting

    func start() async {
        guard canStart, let estimate else { return }
        notice = nil
        let fm = FileManager.default
        // The free-space probe needs a folder that exists.
        try? fm.createDirectory(at: services.exportsDir, withIntermediateDirectories: true)
        switch ExportSpaceCheck.verdict(
            availableBytes: services.freeBytes(services.exportsDir), estimatedBytes: estimate.bytes_high)
        {
        case .insufficient(let needed):
            notice = ExportSpaceCheck.message(neededBytes: needed)
            return
        case .enough:
            break
        }
        phase = .exporting
        fraction = 0
        etaSeconds = nil
        restarts = 0
        cancelRequested = false
        startedAt = Date()
        services.setIdleTimerDisabled(true)

        let throttle = ExportProgressThrottle()
        let progress: @Sendable (ExportWriteProgress) -> Void = { [weak self] p in
            guard throttle.shouldReport(p) else { return }
            Task { @MainActor in self?.report(p) }
        }
        let completion: @Sendable (Result<URL, ExportWriterError>) -> Void = { [weak self] result in
            Task { @MainActor in self?.exportEnded(result) }
        }
        let w: any ExportWriting
        do {
            w =
                separate
                ? try await separateWriter(progress, completion)
                : try await oneWriter(estimate, progress, completion)
        } catch {
            services.setIdleTimerDisabled(false)
            phase = .failed("Export failed: \(EngineErrorText.of(error))")
            return
        }
        writer = w
        if cancelRequested {
            w.cancel()
            return
        }
        w.start()
        if !active { w.pause() }
    }

    private func oneWriter(
        _ estimate: ExportEstimate, _ progress: @escaping @Sendable (ExportWriteProgress) -> Void,
        _ completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) async throws -> any ExportWriting {
        var chosen = settings
        chosen.cover_file = chosen.cover_file && canSaveCover
        let url = services.exportsDir.appendingPathComponent(
            ExportChoices.outputFileName(estimateFile: estimate.file, format: chosen.format))
        try? FileManager.default.removeItem(at: url)
        outputURL = url
        let source = try await backend.startExport(chosen, range: part, outURL: url)
        self.source = source
        return services.makeWriter(
            source, url, ExportChoices.gifRepeat(chosen.gif.repeat_),
            ExportChoices.audioBitrate(chosen, durationNs: estimate.duration_ns), progress, completion)
    }

    private func separateWriter(
        _ progress: @escaping @Sendable (ExportWriteProgress) -> Void,
        _ completion: @escaping @Sendable (Result<URL, ExportWriterError>) -> Void
    ) async throws -> any ExportWriting {
        let source = try await backend.startSeparateExport(
            settings, range: part, outDir: services.exportsDir)
        outputURL = source.folder
        return SeparateExportWriter(source: source, progress: progress, completion: completion)
    }

    func cancel() {
        guard phase == .exporting else { return }
        cancelRequested = true
        writer?.cancel()
    }

    /// D.6: stop pulling frames when the scene resigns active, carry on when it is active again.
    /// The writer itself restarts from frame 0 when it failed while the app was away.
    func sceneActiveChanged(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        guard let writer, phase == .exporting else { return }
        if isActive {
            writer.resume()
        } else {
            writer.pause()
        }
    }

    private func report(_ p: ExportWriteProgress) {
        guard phase == .exporting else { return }
        if p.restarts != restarts {
            restarts = p.restarts
            startedAt = Date()
        }
        fraction = p.fraction
        if let startedAt, p.framesDone > 0, p.framesDone < p.framesTotal {
            let elapsed = Date().timeIntervalSince(startedAt)
            let perFrame = elapsed / Double(p.framesDone)
            etaSeconds = perFrame * Double(p.framesTotal - p.framesDone)
        } else {
            etaSeconds = nil
        }
    }

    private func exportEnded(_ result: Result<URL, ExportWriterError>) {
        guard phase == .exporting else { return }
        writer = nil
        coverURL = source?.coverURL
        source = nil
        services.setIdleTimerDisabled(false)
        switch result {
        case .success(let url):
            fraction = 1
            deliver(url)
        case .failure(.cancelled):
            removeOutput()
            phase = .choosing
            notice = "Export cancelled."
        case .failure(let e):
            removeOutput()
            phase = .failed("Export failed: \(e.message)")
        }
    }

    private func deliver(_ url: URL) {
        switch target {
        case .photos:
            phase = .saving
            Task {
                do {
                    for file in made { try await services.saveToPhotos(file) }
                    phase = .finished("Saved to Photos")
                } catch {
                    // Keep the file: Files still works without Photos access.
                    notice = "\(EngineErrorText.of(error)) You can save the export to Files instead."
                    phase = .awaitingFiles(url)
                }
            }
        case .files:
            phase = .awaitingFiles(url)
        case .mac(let dir):
            do {
                let kept = try ExportsFolder(url: dir).adopt(url)
                keptURL = kept
                outputURL = nil
                phase = .finished(
                    "Saved \u{201C}\(kept.lastPathComponent)\u{201D} in Exports, ready for your Mac and other "
                        + "devices.")
            } catch {
                removeOutput()
                phase = .failed("The export could not be saved: \(EngineErrorText.of(error))")
            }
        case .folder(let dir):
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                for file in made {
                    let target = dir.appendingPathComponent(file.lastPathComponent)
                    guard target != file else { continue }
                    try? fm.removeItem(at: target)
                    try fm.moveItem(at: file, to: target)
                }
                outputURL = nil
                coverURL = nil
                phase = .finished("Saved to \(url.lastPathComponent)")
            } catch {
                removeOutput()
                phase = .failed("The export could not be saved: \(EngineErrorText.of(error))")
            }
        }
    }

    /// The Files picker closed.
    func filesFinished(_ outcome: FilesExportPicker.Outcome) {
        guard case .awaitingFiles = phase else { return }
        switch outcome {
        case .saved:
            removeOutput()
            phase = .finished("Saved to Files")
        case .cancelled:
            notice = "The export is ready but not saved yet."
        }
    }

    /// Back to the choices after a failure.
    func tryAgain() {
        phase = options == nil ? .loading : .choosing
        if options == nil {
            Task { await load() }
        }
    }

    /// The sheet is going away: stop any export, delete leftovers, close what the sheet opened.
    func close() async {
        estimateTask?.cancel()
        if phase == .exporting {
            cancelRequested = true
            writer?.cancel()
        }
        writer = nil
        services.setIdleTimerDisabled(false)
        removeOutput()
        await backend.close()
    }

    private func removeOutput() {
        for file in made { try? FileManager.default.removeItem(at: file) }
        outputURL = nil
        coverURL = nil
    }

    #if DEBUG
        /// `-scExportPhase`: shows a state with fixed numbers for screenshots; no export runs.
        func debugPreview(_ name: String) async {
            await load()
            switch name {
            case "progress":
                phase = .exporting
                fraction = 0.45
                etaSeconds = 12
            case "done":
                phase = .finished("Saved to Photos")
            case "failed":
                phase = .failed("Export failed: the writer stopped")
            default:
                break
            }
        }
    #endif
}

/// Passes on at most one progress report every 100 ms, plus the last frame (writer queues).
nonisolated final class ExportProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Date?
    private let every: TimeInterval

    init(every: TimeInterval = 0.1) {
        self.every = every
    }

    func shouldReport(_ p: ExportWriteProgress) -> Bool {
        lock.withLock {
            let now = Date()
            if p.framesDone >= p.framesTotal || p.framesDone <= 1
                || last.map({ now.timeIntervalSince($0) >= every })
                    ?? true
            {
                last = now
                return true
            }
            return false
        }
    }
}
