import EngineFFI
import Foundation
import Observation
import UIKit

// MARK: - EditorModel: the editor's API for the screen and for tool panels
//
// One `EditorModel` per open editor screen (docs/PLAN.md M3.1). It owns nothing in Rust: the
// `EngineClient` actor owns the `EditorSession`; this model opens it, mirrors its state and sends
// it requests, exactly like the desktop editor page (engine/ui/src/routes/Editor.svelte).
//
// Reading state (all main actor, observable):
//   - `phase`            .opening → .ready (or .failed(message)); .closed after `close()`.
//   - `state`            the `EditorState` from open: tracks, segments, fps, recording length.
//   - `doc`              the current document (`Doc`), replaced on every `editor-doc` update.
//   - `revision`, `canUndo`, `canRedo`, `clipboardNs`, `title`.
//   - `playheadNs`, `playing`   from replies and `editor-playhead` events.
//   - `frame`            the last `editor-frame` (where the canvas, camera and text are drawn,
//                        in drawable pixels of the preview layer; divide by `previewScale`).
//   - `selection`        timeline items (`TimelineItemRef`: clips, camera clips, text, blur boxes).
//   - `range`            a timeline range (Mark In / Mark Out) that delete, copy and cut prefer.
//   - `marks`            shaded spans on the timeline (for example the silences a panel found).
//   - `focusLane`        which extra lane the compact timeline shows (`.text` while a text tool
//                        is open); nil follows the selection.
//   - `timeline`         the `TimelineModel` built from all of the above.
//   - `errorMessage`, `notice`   the status line under the timeline.
//
// Changing the document (every change is one undoable step in Rust):
//   - `send(_ op: EditOp, coalesce:)`   any `EditOp`, as the desktop sends it. Edits with the same
//                        `coalesce` key merge into one undo step (a slider drag); `seal()` ends a run.
//   - `undo()`, `redo()`, `copy()`, `cut()`, `paste()`.
//   - Clip edits: `split()`, `deleteSelection()`, `duplicate()`, `setSpeed(_:)`, `setMuted(_:)`,
//     and the timeline intents in `timelineActions` (trim, move, slide, retime).
//   - `rename(_:)`.
//
// Other session actions (panels): `call(_:argsJSON:)` returns the raw reply of any
// `EditorSession.call` action (docs/FFI.md), `request(_:argsJSON:as:)` decodes it.
//
// Playback: `play()`, `pause()`, `togglePlay()`, `seek(_:done:)` (main-thread safe in Rust).
//
// Lifecycle: `open()` once; `close()` when leaving the editor (detaches the preview, then
// closes the session, which saves). The preview calls `attachLayer`/`resizeLayer`/`detachLayer`.
@Observable
final class EditorModel {
    enum Phase: Equatable {
        case opening
        case ready
        case failed(String)
        case closed
    }

    let app: AppModel
    let projectDir: String

    private(set) var phase: Phase = .opening

    // Document
    private(set) var state: EditorState?
    private(set) var doc: Doc?
    private(set) var revision: Int64 = 0
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var title = ""
    private(set) var clipboardNs: Int64 = 0
    private(set) var frame: EditorFrame?

    // Playback
    private(set) var playheadNs: Int64 = 0
    /// A panel asked to record a camera take or a voice-over; the editor screen shows the recorder.
    var takeRequested: TakeKind?
    /// Someone asked to join another recording; the editor screen shows the sheet.
    var joinRequested = false
    /// Someone asked for the Speech sheet; the editor screen shows it.
    private(set) var speechRequested: SpeechRequest?
    /// What was typed and isn't on the timeline, by the track it changes, or "" for new speech.
    @ObservationIgnored private var speechDrafts: [String: SpeechAsked] = [:]
    private(set) var playing = false
    private(set) var scrubbing = false

    // What the user picked
    var selection: Set<TimelineItemRef> = []
    var range: TimelineRange?
    var marks: [TimelineRange] = []
    var focusLane: TimelineLaneKind?
    var pxPerSec: Double = 40
    var snapping: Bool {
        didSet { UserDefaults.standard.set(snapping, forKey: Self.snappingKey) }
    }
    /// True once the zoom was fitted to the timeline's width for this project.
    var zoomFitted = false
    /// J/K/L shuttle speed (desktop `shuttleRate`, EditorKeyboard.swift): 0 when off, else ±2 or
    /// ±4 times, or -1 for one-times backwards. One-times forward is ordinary playback.
    var shuttleRate = 0
    @ObservationIgnored var shuttleTask: Task<Void, Never>?
    /// The text or picture ⌘C or ⌘X took (desktop `itemClipboard`); ⌘V pastes it at the playhead.
    var itemClipboard: ItemClipboard?

    enum ItemClipboard {
        case text(TextItem)
        case picture(Picture)
    }

    /// What is being copied into the project.
    private(set) var adding: Adding?
    /// How much of a video has been read for it, or of speech is made, 0 to 1.
    private(set) var addingFraction: Double?
    @ObservationIgnored private var transcoding: ImportTranscoder?

    enum Adding {
        case picture
        case video
        case sticker
        case music
        case effect
        case recording
        case speech

        var status: String {
            switch self {
            case .picture: "Adding the picture…"
            case .video: "Adding the video…"
            case .sticker: "Adding the sticker…"
            case .music: "Adding the music…"
            case .effect: "Adding the sound…"
            case .recording: "Joining the recording…"
            case .speech: "Making the speech…"
            }
        }
    }

    /// A recording of the camera that could not be added, or was cut off (iOS ADR-094).
    private(set) var kept: KeptTake?
    private(set) var addingKept = false

    // Status line
    var errorMessage: String?
    var notice: String?

    // Timeline media
    private(set) var media = EditorMediaState()
    /// Changes when thumbnails were decoded, so the timeline redraws.
    private(set) var thumbGeneration = 0
    private(set) var timelineBase = TimelineModel()

    @ObservationIgnored private var session: EditorSession?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var layerChain: Task<Void, Never>?
    @ObservationIgnored private weak var layerView: MetalLayerView?
    @ObservationIgnored private let loader: EditorMediaLoader
    @ObservationIgnored private var diskThumbs: [EditorMediaLoader.Lane: TimelineThumbs] = [:]
    @ObservationIgnored private var decoding: Set<String> = []
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    static let snappingKey = "sc.editor.snapping"

    init(app: AppModel, projectDir: String) {
        self.app = app
        self.projectDir = projectDir
        self.loader = EditorMediaLoader(projectDir: projectDir)
        self.snapping = UserDefaults.standard.object(forKey: Self.snappingKey) as? Bool ?? true
        BundledFonts.registerOnce()
    }

    var client: EngineClient? { app.client }

    // MARK: Derived

    var durationNs: Int64 { doc.map(EditorTimelineMapping.duration) ?? 0 }
    var fps: Int { state?.fps ?? 30 }
    var hasCamera: Bool { !(doc?.camera_layout.overlays.isEmpty ?? true) }
    var selectedClipIDs: [String] { EditorEdits.clipIDs(selection) }
    var selectedClips: [Clip] { doc.map { EditorEdits.selectedClips(doc: $0, selection: selection) } ?? [] }
    /// The screen scale of the preview layer, for converting `frame` pixels to points.
    var previewScale: CGFloat { layerView?.metalLayer.contentsScale ?? 1 }

    /// Everything the timeline draws.
    var timeline: TimelineModel {
        var m = timelineBase
        m.selection = selection
        m.range = range
        m.marks = marks
        m.playheadNs = playheadNs
        m.pxPerSec = pxPerSec
        m.snapping = snapping
        m.focusLane = focusLane
        return m
    }

    // MARK: Open and close

    /// Opens the session and loads its state. Safe to call again after a failure.
    func open() async {
        guard phase != .ready else { return }
        guard let client else {
            phase = .failed(app.startupError ?? "The engine did not start.")
            return
        }
        phase = .opening
        startObserving()
        do {
            let s = try await client.openEditor(dir: projectDir)
            session = s
            let st = try EngineJSON.decode(EditorState.self, from: try await client.editor("state"))
            apply(state: st)
            phase = .ready
            refreshKept()
            reloadPeaks()
            layerView?.reattach()
        } catch {
            phase = .failed(EngineErrorText.of(error))
        }
    }

    /// Leaves the editor: pauses, detaches the preview layer, then closes the session (which
    /// writes unsaved edits and moves the folder to a changed title).
    func close() async {
        guard phase != .closed else { return }
        if phase == .ready, let typed = typedMarker { await renameMarker(typed.id, typed.name) }
        guard phase != .closed else { return }
        phase = .closed
        transcoding?.cancel()
        stopShuttle()
        stopObserving()
        if let view = layerView { detachLayer(view) }
        await layerChain?.value
        if let client, session != nil, await client.openSessionDir == projectDir {
            if playing { _ = try? await client.editor("pause") }
            await client.closeEditor()
        }
        session = nil
        playing = false
    }

    private func apply(state st: EditorState) {
        state = st
        doc = st.doc
        markers = st.markers ?? []
        hasClicks = st.has_clicks ?? false
        knowsClicks = st.knows_clicks ?? true
        findsText = st.finds_text ?? false
        chapters = st.chapters ?? Chapters()
        revision = st.revision
        canUndo = st.can_undo
        canRedo = st.can_redo
        title = st.title
        playheadNs = st.playhead_tl_ns
        playing = st.playing
        clipboardNs = st.clipboard_ns
        selection = []
        range = nil
        zoomFitted = false
        rebuildTimeline()
    }

    // MARK: Events

    private func startObserving() {
        guard eventsTask == nil else { return }
        let stream = EngineEventHub.shared.events()
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                self.handle(event)
            }
        }
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: .editorReattachPreview, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.becameActive() }
            })
        observers.append(
            nc.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
            ) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.memoryWarning() }
            })
    }

    private func stopObserving() {
        eventsTask?.cancel()
        eventsTask = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }

    /// Applies one engine event (also used by tests).
    func handle(_ event: EngineEvent) {
        switch event {
        case .editorDoc(let u):
            // An edit's reply brings the same document, and the playhead may have moved since.
            if u.revision.map({ $0 > revision }) ?? true { absorb(u) }
        case .editorPlayhead(let p):
            playing = p.playing
            if !scrubbing { playheadNs = p.tl_ns }
        case .editorFrame(let f):
            frame = f
        case .editorMedia(let m):
            if m.peaks == true {
                reloadPeaks()
            }
            if let t = m.thumbs { thumbsReady(.screen, t) }
            if let t = m.camera_thumbs { thumbsReady(.camera, t) }
            if let t = m.take_thumbs, let id = t.take { thumbsReady(.take(id), t) }
        case .other(let name, let payload) where name == "project-renamed":
            guard case .object(let o) = payload, case .string(let t)? = o["title"] else { return }
            let mine = [o["from"], o["to"]].contains { v in
                if case .string(let s)? = v { return s == state?.project_dir || s == projectDir }
                return false
            }
            if mine { title = t }
        case .other(let name, .object(let o)) where name == "sensitive-progress":
            findingFraction = o["fraction"]?.doubleValue ?? findingFraction
        case .other(let name, .object(let o)) where name == "speech-progress":
            if adding == .speech { addingFraction = o["fraction"]?.doubleValue ?? addingFraction }
        default:
            break
        }
    }

    /// Takes a `DocUpdate` from a reply or an `editor-doc` event (desktop `absorb`). An update
    /// older than the one already shown never replaces the document.
    func absorb(_ u: DocUpdate) {
        let fresh = (u.revision ?? revision) >= revision
        if let r = u.revision { revision = max(revision, r) }
        if fresh {
            if let d = u.doc {
                doc = d
                selection = EditorEdits.prune(selection, doc: d)
            }
            if let m = u.markers { markers = m }
            if let c = u.chapters { chapters = c }
            if let x = u.can_undo { canUndo = x }
            if let x = u.can_redo { canRedo = x }
        }
        if let p = u.playhead_tl_ns, !playing, !scrubbing { playheadNs = p }
        if let c = u.clipboard_ns { clipboardNs = c }
        if fresh, u.doc != nil { rebuildTimeline() }
    }

    private func rebuildTimeline() {
        guard let doc else {
            timelineBase = TimelineModel()
            return
        }
        timelineBase = EditorTimelineMapping.timeline(doc: doc, tracks: state?.tracks ?? [], media: media)
        timelineBase.takes = takeIDs
        timelineBase.markers = markers.map { TimelineMarkerFlag(tlNs: $0.tl_ns, label: $0.label) }
    }

    /// Recording markers on the timeline, oldest first (desktop ADR-085).
    private(set) var markers: [TimelineMarkerItem] = []

    /// The recording kept its clicks (only those from a Mac or a PC do).
    private(set) var hasClicks = false

    /// The pointer log tells clicks; without them zooms go where the pointer rests (desktop
    /// ADR-116).
    private(set) var knowsClicks = true

    /// Text to hide can be looked for (desktop ADR-113).
    private(set) var findsText = false

    /// The named markers as video chapters (desktop ADR-111).
    private(set) var chapters = Chapters()

    /// How far the search for text to hide is, from 0 to 1.
    private(set) var findingFraction = 0.0

    /// The new marker whose name the Markers panel asks for.
    var namingMarker: String?
    /// A marker's name as typed so far; the editor closing keeps it.
    @ObservationIgnored var typedMarker: (id: String, name: String)?

    /// A frame saved as a picture; the editor screen shows it.
    var savedFrame: SavedFrame?
    private(set) var savingFrame = false

    /// `;` and `'` (desktop `jumpMarker`): the previous or next marker from the playhead, more than
    /// half a frame away.
    func jumpMarker(_ dir: Int) {
        let eps = Int64(500_000_000 / max(state?.fps ?? 30, 1))
        if let t = Self.markerJump(markers.map(\.tl_ns), from: playheadNs, dir: dir, eps: eps) {
            seek(t, done: true)
        }
    }

    nonisolated static func markerJump(_ times: [Int64], from t: Int64, dir: Int, eps: Int64) -> Int64? {
        dir > 0 ? times.first { $0 > t + eps } : times.last { $0 < t - eps }
    }

    /// The camera takes' camera track ids (desktop ADR-080: a take's camera track is its id).
    var takeIDs: [String] {
        (state?.tracks ?? []).compactMap { $0.take == $0.id ? $0.id : nil }
    }

    private func reloadPeaks() {
        let voices = (state?.tracks ?? []).filter { $0.kind == .voiceOver || $0.kind == .music }.map(\.id)
        loader.loadPeaks(takes: takeIDs, voices: voices) { [weak self] p in self?.setPeaks(p) }
    }

    private func setPeaks(_ p: EditorMediaLoader.Peaks) {
        media.peaksAll = p.all
        media.peaksMic = p.mic
        media.peaksSystem = p.system
        media.takePeaks = p.takes
        media.voicePeaks = p.voices
        rebuildTimeline()
    }

    private func decoded(_ lane: EditorMediaLoader.Lane) -> TimelineThumbs? {
        switch lane {
        case .screen: media.thumbs
        case .camera: media.cameraThumbs
        case .take(let id): media.takeThumbs[id]
        }
    }

    // MARK: Thumbnails

    private func thumbsReady(_ lane: EditorMediaLoader.Lane, _ t: ThumbsReady) {
        let step = Int(t.step_ms)
        var disk = diskThumbs[lane]
        if disk == nil || disk?.stepMs != step || disk?.count != t.count || disk?.w != t.w || disk?.h != t.h {
            disk = TimelineThumbs(stepMs: step, count: t.count, w: t.w, h: t.h, ready: [])
            setDecoded(lane, TimelineThumbs(stepMs: step, count: t.count, w: t.w, h: t.h, ready: []))
        }
        let new = t.ready.map(Int.init).filter { !(disk?.ready.contains($0) ?? false) }
        disk?.ready.formUnion(new)
        diskThumbs[lane] = disk
        decode(lane, new)
    }

    private func decode(_ lane: EditorMediaLoader.Lane, _ indexes: [Int]) {
        guard let set = diskThumbs[lane] else { return }
        let step = set.stepMs
        let todo = indexes.filter { decoding.insert("\(lane.prefix)\(step)-\($0)").inserted }
        loader.decode(lane, stepMs: step, indexes: todo) { [weak self] done in
            guard let self else { return }
            for i in todo { self.decoding.remove("\(lane.prefix)\(step)-\(i)") }
            guard var cur = self.decoded(lane), cur.stepMs == step else { return }
            cur.ready.formUnion(done)
            self.setDecoded(lane, cur)
        }
    }

    private func setDecoded(_ lane: EditorMediaLoader.Lane, _ t: TimelineThumbs) {
        switch lane {
        case .screen: media.thumbs = t
        case .camera: media.cameraThumbs = t
        case .take(let id): media.takeThumbs[id] = t
        }
        thumbGeneration &+= 1
        rebuildTimeline()
    }

    /// The timeline's thumbnail source: a decoded image, or nil (and a decode is queued when the
    /// cache let an image go).
    func thumbnail(_ kind: TimelineItemKind, take: String? = nil, _ index: Int) -> UIImage? {
        let lane: EditorMediaLoader.Lane =
            if let take { .take(take) } else { kind == .cameraClip ? .camera : .screen }
        guard let set = decoded(lane) else { return nil }
        if let img = loader.cached(lane, stepMs: set.stepMs, index: index) { return img }
        if set.ready.contains(index) { decode(lane, [index]) }
        return nil
    }

    /// The picture of a thumbnail, while it is in memory.
    func image(_ still: EffectStore.LookSource) -> UIImage? {
        guard case .lane(let lane, let stepMs, let index) = still else { return nil }
        return loader.cached(lane, stepMs: stepMs, index: index)
    }

    /// Memory warning (docs/PLAN.md D.6): drops the decoded thumbnails. They are decoded again
    /// only when the timeline asks for one (`thumbnail(_:_:)` queues it), not all at once.
    private func memoryWarning() {
        loader.dropImages()
        thumbGeneration &+= 1
    }

    // MARK: Requests

    /// Any `EditorSession.call` action; the raw JSON reply.
    func call(_ action: String, argsJSON: String = EngineArgs.none) async throws -> Data {
        guard let client else { throw EngineClientError.noSession }
        return try await client.editorRaw(action, argsJSON: argsJSON)
    }

    func callAside(_ action: String) async throws -> Data { try await callAside(action, EngineArgs.none) }

    func callAside(_ action: String, _ argsJSON: String) async throws -> Data {
        guard let client else { throw EngineClientError.noSession }
        return try await client.editorAside(action, argsJSON: argsJSON)
    }

    /// Any `EditorSession.call` action, its reply decoded.
    func request<T: Decodable>(_ action: String, argsJSON: String = EngineArgs.none, as: T.Type) async throws
        -> T
    {
        try EngineJSON.decode(T.self, from: try await call(action, argsJSON: argsJSON))
    }

    /// Runs a request that answers a `DocUpdate`; shows its error in the status line.
    @discardableResult
    private func update(_ action: String, _ args: () throws -> String) async -> DocUpdate? {
        do {
            let u = try await request(action, argsJSON: try args(), as: DocUpdate.self)
            errorMessage = nil
            absorb(u)
            return u
        } catch {
            errorMessage = EngineErrorText.of(error)
            return nil
        }
    }

    /// Sends one edit. Returns true when the document changed.
    @discardableResult
    func send(_ op: EditOp, coalesce: String? = nil) async -> Bool {
        await update("edit") { try EngineArgs.edit(op, coalesce: coalesce) }?.doc != nil
    }

    /// Ends the current coalescing run, so the next edit is its own undo step.
    func seal() async {
        await update("seal") { EngineArgs.none }
    }

    /// Zooms that follow the recording's clicks, in place of the ones made before.
    func zoomToClicks() async { await update("zoom_to_clicks") { EngineArgs.none } }

    // MARK: Markers (desktop ADR-111)

    /// Marks the playhead's place in the recording and returns the marker's id.
    @discardableResult
    func addMarker() async -> String? {
        guard let doc, playheadNs < durationNs else { return nil }
        guard let at = RecordingSpans.at(playheadNs, doc: doc), !at.clip.hidden else {
            errorMessage = "A marker needs a place where the screen shows."
            return nil
        }
        let id = TextEdits.newID()
        guard await send(.upsertMarker(marker: Marker(id: id, t_rec_ns: at.rec))) else { return nil }
        namingMarker = id
        return id
    }

    func renameMarker(_ id: String, _ name: String) async {
        guard var marker = doc?.markers.first(where: { $0.id == id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != marker.label ?? "" else { return }
        marker.label = name
        await send(.upsertMarker(marker: marker))
    }

    func deleteMarker(_ id: String) async { await send(.deleteMarkers(ids: [id])) }

    // MARK: Text to hide (desktop ADR-113)

    /// Looks through the recording for text that may be private; nil when it was stopped. It takes a
    /// while, so it runs beside the `EngineClient` actor, which the editor keeps using.
    func findSensitive() async throws -> [SensitiveText]? {
        findingFraction = 0
        return try EngineJSON.decode([SensitiveText]?.self, from: try await callAside("sensitive_find"))
    }

    func stopFindingSensitive() {
        _ = try? session?.call(action: "sensitive_stop", argsJson: EngineArgs.none)
    }

    // MARK: Earlier versions and saved frames (desktop ADR-112, ADR-115)

    func versions() async throws -> [ProjectVersion] {
        try await request("versions", as: [ProjectVersion].self)
    }

    /// Brings back an earlier version's edits as one undo step. Returns false when it failed.
    func restore(_ version: ProjectVersion) async -> Bool {
        await update("restore_version") { try EngineJSON.args(["name": version.name]) } != nil
    }

    /// Saves the frame at the playhead as a picture at the project's full size.
    func saveFrame() async {
        guard doc != nil, !savingFrame else { return }
        savingFrame = true
        defer { savingFrame = false }
        await pause()
        do {
            let reply = try await request(
                "export_frame", argsJSON: try EngineArgs.exportFrame(at: playheadNs), as: PosterReply.self)
            errorMessage = nil
            savedFrame = SavedFrame(url: URL(fileURLWithPath: reply.path))
        } catch {
            errorMessage = EngineErrorText.of(error)
        }
    }

    func undo() async { await update("undo") { EngineArgs.none } }

    /// Adds a camera take recorded while the timeline played (desktop ADR-080, iOS ADR-065): its
    /// files move into the project and its clip goes on the camera lane as one undo step.
    func addTake(_ spec: TakeSpec) async throws {
        let json = "{\"take\":" + (try RecordingJSON.encode(spec)) + "}"
        let st = try EngineJSON.decode(EditorState.self, from: try await call("add_take", argsJSON: json))
        apply(state: st)
        reloadPeaks()
    }

    /// Adds a voice-over recorded while the timeline played (desktop ADR-106) and selects it.
    func addVoice(_ spec: VoiceSpec) async throws {
        let had = Set(doc?.sounds.map(\.id) ?? [])
        let json = "{\"voice\":" + (try RecordingJSON.encode(spec)) + "}"
        let st = try EngineJSON.decode(EditorState.self, from: try await call("add_voice", argsJSON: json))
        apply(state: st)
        reloadPeaks()
        if let new = st.doc.sounds.first(where: { !had.contains($0.id) }) { selection = [.voice(new.id)] }
    }

    // MARK: Pictures, music and other recordings (desktop ADR-121, ADR-122, ADR-124)

    /// Puts a picture from Photos or Files over the video at the playhead and selects it.
    func addPicture(_ load: @escaping () async throws -> Data) async {
        let dir = app.paths.tmp
        await add(.picture) { [self] in
            let data = try await load()
            let url = try await Task.detached { try BackgroundImageFile.write(data, in: dir) }.value
            defer { try? FileManager.default.removeItem(at: url) }
            return try await callAside("add_picture", try EngineArgs.picture(path: url.path))
        }
    }

    /// Lays a video from Photos or Files over the video at the playhead and selects it. `load`
    /// brings a copy to work on.
    func addVideo(_ load: @escaping () async throws -> PickedMovie) async {
        let at = playheadNs
        await add(.video) { [self] in
            let movie = try await load()
            defer { movie.remove() }
            let upright = app.paths.tmp.appendingPathComponent("film-\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: upright) }
            let info = try await ImportClipInfo.probe(movie.url)
            let free = try? ExportSpaceCheck.availableBytes(at: app.paths.tmp)
            if case .insufficient(let needed) = ImportJob.spaceVerdict(info: info, available: free) {
                throw ImportError.notEnoughSpace(neededBytes: needed)
            }
            guard phase == .ready else { throw ImportError.cancelled }
            let copy = ImportTranscoder(source: movie.url, info: info)
            transcoding = copy
            defer { transcoding = nil }
            _ = try await copy.run(videoURL: upright, audioURL: nil) { [weak self] f in
                Task { @MainActor in self?.addingFraction = f }
            }
            return try await callAside(
                "add_video",
                try EngineArgs.video(
                    path: movie.url.path, video: upright.path, name: movie.title, at: at))
        }
        addingFraction = nil
    }

    /// Stops reading a video, or making speech, that is being added.
    func cancelAdding() {
        transcoding?.cancel()
        if adding == .speech { stopSpeech() }
    }

    func addSticker(_ id: String) async {
        await add(.sticker) { [self] in try await callAside("add_sticker", try EngineArgs.effect(id: id)) }
    }

    /// Adds a sound effect at the playhead and selects it.
    func addEffect(_ id: String) async {
        await add(.effect) { [self] in try await callAside("add_effect", try EngineArgs.effect(id: id)) }
    }

    // MARK: Text to speech (ADR-116)

    /// Opens the Speech sheet for new speech, or to change what `track` says.
    func askForSpeech(track: String? = nil) {
        guard phase == .ready, adding == nil else { return }
        stopShuttle()
        speechRequested = SpeechRequest(track: track)
        Task { await pause() }
    }

    /// What is being added, and how much of it is done when that is known.
    var addingStatus: String? {
        guard let adding else { return nil }
        guard adding == .speech, let addingFraction else { return adding.status }
        return "\(adding.status) \(Int((addingFraction * 100).rounded())) %"
    }

    func speechClosed() { speechRequested = nil }

    func speechDraft(_ track: String?) -> SpeechAsked? {
        let speech = state?.tracks.first { $0.id == track }?.speech
        return speechDrafts[track ?? ""] ?? speech.map(SpeechText.asked)
    }

    /// The Speech sheet closed without adding what was typed: new speech starts from it next time.
    func closeSpeech(_ track: String?, _ asked: SpeechAsked) {
        speechDrafts[track ?? ""] = track == nil ? asked : nil
        Task { _ = try? await callAside("speech_close") }
    }

    func stopSpeech() { _ = try? session?.call(action: "speech_stop", argsJson: EngineArgs.none) }

    /// Puts the speech at the playhead, or in place of what `track` says.
    func addSpeech(_ asked: SpeechAsked, track: String?, atMarkers: Bool, captions: Bool) async {
        speechDrafts[track ?? ""] = asked
        addingFraction = 0
        let done = await add(.speech) { [self] in
            try await callAside(
                "speech_add",
                try EngineArgs.speechAdd(asked, instead: track, atMarkers: atMarkers, captions: captions))
        }
        addingFraction = nil
        if done { speechDrafts[track ?? ""] = nil }
    }

    /// Makes captions of the typed text, or removes those.
    func captionSpeech(_ on: Bool) async {
        await update(on ? "speech_caption" : "speech_uncaption") { EngineArgs.none }
    }

    /// Copies a picture into the project for an edit to name; nil when it could not be.
    func addAsset(_ load: () async throws -> Data) async -> String? {
        do {
            let data = try await load()
            let dir = app.paths.tmp
            let url = try await Task.detached { try BackgroundImageFile.write(data, in: dir) }.value
            defer { try? FileManager.default.removeItem(at: url) }
            let reply = try await callAside("add_asset", try EngineArgs.picture(path: url.path))
            return try EngineJSON.decode(AddedAsset.self, from: reply).file
        } catch {
            errorMessage = EngineErrorText.of(error)
            return nil
        }
    }

    /// Lays the sound of a file under the video from the playhead and selects it.
    func addMusic(_ file: URL) async {
        await add(.music) { [self] in
            let copy = try await Task.detached { try PickedMovie(copying: file) }.value
            defer { copy.remove() }
            let name = file.deletingPathExtension().lastPathComponent
            return try await callAside("add_music", try EngineArgs.music(path: copy.url.path, name: name))
        }
    }

    /// Returns false when it could not be joined; `errorMessage` says why.
    func join(_ item: ProjectSummary, _ part: JoinPart, at tlNs: Int64) async -> Bool {
        await add(.recording) { [self] in
            try await callAside(
                "add_recording", try EngineArgs.recording(name: item.folderName, part: part, at: tlNs))
        }
    }

    @discardableResult
    private func add(_ what: Adding, _ work: () async throws -> Data) async -> Bool {
        guard phase == .ready, adding == nil else { return false }
        adding = what
        errorMessage = nil
        defer { adding = nil }
        stopShuttle()
        await pause()
        do {
            let reply = try EngineJSON.decode(EditorState?.self, from: try await work())
            guard let st = reply, phase == .ready else { return false }
            apply(state: st)
            reloadPeaks()
            showAdded(st)
            return true
        } catch ImportError.cancelled {
            return false
        } catch {
            if phase == .ready { errorMessage = EngineErrorText.of(error) }
            return false
        }
    }

    private func showAdded(_ st: EditorState) {
        if let id = st.added?.picture, let p = st.doc.pictures.first(where: { $0.id == id }) {
            selection = [.picture(id)]
            seek(PictureEdits.visibleAt(p), done: true)
        } else if let id = st.added?.sound, let s = st.doc.sounds.first(where: { $0.id == id }) {
            selection = [VoiceEdits.ref(st.tracks, s)]
            let end = st.doc.sounds.filter { $0.track_id == s.track_id }.map(\.endTlNs).max()
            if SpeechText.of(st.tracks, s) != nil, let end,
                let over = SpeechText.overrun(end: end, total: durationNs)
            {
                show(notice: over)
            }
        } else if let title = st.added?.recording {
            show(notice: "“\(title)” is part of this video now")
        }
    }

    /// Adds a take from its folder and deletes that.
    func add(_ take: KeptTake) async throws {
        let note = try await take.ready()
        if var spec = note.take {
            // The timeline may have been cut since.
            if spec.atTlNs >= durationNs { spec.atTlNs = playheadNs }
            try await addTake(spec)
        } else if var spec = note.voice {
            if spec.atTlNs >= durationNs { spec.atTlNs = playheadNs }
            try await addVoice(spec)
        } else if let spec = note.tracks, let client {
            await close()
            do {
                _ = try await client.addTracks(dir: projectDir, specJSON: try RecordingJSON.encode(spec))
            } catch {
                await open()
                throw error
            }
            await open()
        }
        take.delete()
    }

    func refreshKept() {
        guard phase == .ready else { return }
        kept = KeptTake.first(in: projectDir)
    }

    func addKept() async {
        guard let take = kept, !addingKept else { return }
        addingKept = true
        defer { addingKept = false }
        do {
            try await add(take)
            Announce.say("The recording was added.")
        } catch {
            errorMessage = "The recording could not be added. \(EngineErrorText.of(error))"
        }
        refreshKept()
    }

    func deleteKept() {
        kept?.delete()
        refreshKept()
    }

    /// Mutes or unmutes playback (a camera take records over silent playback unless asked).
    func setPlaybackMuted(_ muted: Bool) async {
        _ = try? await call("set_muted", argsJSON: "{\"muted\":\(muted)}")
    }

    /// Even loudness and less noise (desktop ADR-107). Each voice is listened to the first time, so
    /// this can take a few seconds.
    func setSoundFix(evenLoudness: Bool, lessNoise: Bool) async {
        await update("sound_fix") {
            "{\"even_loudness\":\(evenLoudness),\"less_noise\":\(lessNoise)}"
        }
    }

    func redo() async { await update("redo") { EngineArgs.none } }

    // MARK: Clip edits (desktop Editor.svelte)

    func split() async {
        guard let doc else { return }
        await send(EditorEdits.split(doc: doc, selection: selection, playheadNs: playheadNs))
    }

    /// Keeps the picture still at the playhead (desktop `hold`, key H) and selects the held frame.
    func hold() async {
        guard doc != nil else { return }
        if playing { await pause() }
        let at = min(max(playheadNs, 0), durationNs)
        guard await send(.hold(at_tl_ns: at, len_ns: TimelineMath.holdDefaultNs)), let doc else { return }
        let clips = EditorTimelineMapping.clips(doc.edl)
        let st = TimelineMath.starts(clips)
        if let held = TimelineMath.locate(clips, st, min(at, durationNs - 1)), clips[held.index].isHold {
            selection = [.clip(clips[held.index].id)]
        }
    }

    /// The voice-over or music that is selected by itself.
    var selectedSound: Sound? {
        guard selection.count == 1, let v = selection.first, v.kind.isSound else { return nil }
        return doc?.sounds.first { $0.id == v.id }
    }

    func deleteSelection() async {
        guard let op = EditorEdits.delete(selection: selection, range: range) else { return }
        await send(op)
        if case .deleteRange(let a, _) = op { seek(a, done: true) }
        range = nil
    }

    func duplicate() async {
        guard let op = EditorEdits.duplicate(selection: selection) else { return }
        await send(op)
    }

    func setSpeed(_ speed: Speed) async {
        guard let op = EditorEdits.setSpeed(selection: selection, speed: speed) else { return }
        await send(op)
    }

    func setMuted(_ muted: Bool) async {
        guard let op = EditorEdits.setMuted(selection: selection, muted: muted) else { return }
        await send(op)
    }

    /// Mutes the selected clips, or unmutes them when they are all muted already.
    func toggleMute() async {
        let clips = selectedClips
        guard !clips.isEmpty else { return }
        await setMuted(!clips.allSatisfy(\.muted))
    }

    func copy() async {
        guard let s = EditorEdits.target(selection: selection, range: range) else { return }
        if await update("copy", { try EngineArgs.copy(s) }) != nil { show(notice: "Copied") }
    }

    func cut() async {
        guard let s = EditorEdits.target(selection: selection, range: range) else { return }
        if await update("cut", { try EngineArgs.cut(s) }) != nil {
            range = nil
            show(notice: "Cut")
        }
    }

    func paste() async {
        guard clipboardNs > 0 else { return }
        await update("paste") { try EngineArgs.paste(at: playheadNs) }
    }

    func markIn() { range = EditorEdits.markIn(range: range, playheadNs: playheadNs, durationNs: durationNs) }

    func markOut() { range = EditorEdits.markOut(range: range, playheadNs: playheadNs) }

    func clearRange() { range = nil }

    func selectAll() { selection = Set((doc?.edl.clips ?? []).map { .clip($0.id) }) }

    func clearSelection() {
        selection = []
        range = nil
    }

    // MARK: Rename

    /// Renames the project (desktop `commitTitle`): blank or unchanged titles are ignored; the
    /// folder follows when the editor closes.
    func rename(_ draft: String) async {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != title, let client else { return }
        let prev = title
        title = t
        do {
            _ = try await call("rename", argsJSON: try EngineArgs.rename(title: t))
            errorMessage = nil
        } catch {
            do {
                let name = (projectDir as NSString).lastPathComponent
                _ = try await client.app("library_rename", ["name": name, "title": t])
                errorMessage = nil
            } catch {
                title = prev
                errorMessage = EngineErrorText.of(error)
            }
        }
    }

    // MARK: Playback

    func play() async {
        guard !playing else { return }
        scrubbing = false
        await playState("play") { try EngineArgs.play(from: playheadNs) }
    }

    func pause() async {
        guard playing else { return }
        await playState("pause") { EngineArgs.none }
    }

    func togglePlay() async {
        if playing { await pause() } else { await play() }
    }

    private func playState(_ action: String, _ args: () throws -> String) async {
        do {
            let r = try await request(action, argsJSON: try args(), as: PlayState.self)
            playing = r.playing
            playheadNs = r.playhead_tl_ns
            errorMessage = nil
        } catch {
            errorMessage = EngineErrorText.of(error)
        }
    }

    /// Moves the playhead; `done` is false while a scrub is still going. Seeking is safe from
    /// the main thread (docs/FFI.md).
    func seek(_ tlNs: Int64, done: Bool) {
        scrubbing = !done
        playheadNs = min(max(tlNs, 0), durationNs)
        session?.seek(tlNs: playheadNs)
    }

    // MARK: Timeline intents

    var timelineActions: TimelineView.Actions {
        var a = TimelineView.Actions()
        a.seek = { [weak self] t, done in self?.seek(t, done: done) }
        a.select = { [weak self] ref, additive in
            guard let self else { return }
            selection = EditorEdits.select(ref, additive: additive, in: selection)
        }
        a.trim = { [weak self] ref, edge, rec in
            Task { await self?.send(EditorEdits.trim(clip: ref, edge: edge, recNs: rec)) }
        }
        a.holdLength = { [weak self] ref, len in
            Task { await self?.send(.setHoldLength(id: ref.id, len_ns: len)) }
        }
        a.move = { [weak self] ref, to in
            Task { await self?.send(EditorEdits.move(clip: ref, toIndex: to)) }
        }
        a.slide = { [weak self] ref, by in
            Task { await self?.send(EditorEdits.slide(clip: ref, byNs: by)) }
        }
        a.retime = { [weak self] ref, s, e in
            guard let self, let doc else { return }
            if let op = EditorEdits.retime(doc: doc, ref: ref, startNs: s, endNs: e) {
                Task { await self.send(op) }
            }
        }
        a.zoomChanged = { [weak self] px in self?.pxPerSec = px }
        return a
    }

    /// Fits the zoom to a track area `width` points wide, once per project.
    func fitZoomIfNeeded(trackWidth: Double) {
        guard !zoomFitted, durationNs > 0, trackWidth > 0 else { return }
        pxPerSec = TimelineMath.fitPxPerSec(trackWidth: trackWidth, duration: durationNs)
        zoomFitted = true
    }

    func zoom(by factor: Double) {
        pxPerSec = TimelineMath.clampZoom(pxPerSec * factor)
    }

    // MARK: Preview layer

    /// The preview view was made; it is attached once laid out and the session is open.
    func previewMade(_ view: MetalLayerView) {
        layerView = view
    }

    /// The preview view laid out for the first time (or again after `reattach`).
    func attachLayer(widthPx: UInt32, heightPx: UInt32) {
        guard let view = layerView, let session, let client, phase == .ready else { return }
        let keep = EditorLayerKeepAlive(view)
        let ptr = view.layerPointer
        chainLayer { [weak self] in
            do {
                try await client.attachLayer(session, layer: ptr, widthPx: widthPx, heightPx: heightPx)
            } catch {
                self?.errorMessage = "The preview could not start: \(EngineErrorText.of(error))"
            }
            _ = keep
        }
    }

    func resizeLayer(widthPx: UInt32, heightPx: UInt32) {
        guard let session, phase == .ready else { return }
        chainLayer { session.resize(widthPx: widthPx, heightPx: heightPx) }
    }

    /// The preview left the window: the surface is dropped before the view may go away.
    func detachLayer() {
        guard let view = layerView else { return }
        detachLayer(view)
    }

    private func detachLayer(_ view: MetalLayerView) {
        guard let session, let client else { return }
        let keep = EditorLayerKeepAlive(view)
        chainLayer {
            await client.detachLayer(session)
            _ = keep
        }
    }

    /// Runs layer calls one after another, in the order the view asked for them.
    private func chainLayer(_ work: @escaping @MainActor () async -> Void) {
        let prev = layerChain
        layerChain = Task {
            await prev?.value
            await work()
        }
    }

    private func becameActive() {
        guard phase == .ready else { return }
        layerView?.reattach()
    }

    // MARK: Status

    func show(notice text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}
