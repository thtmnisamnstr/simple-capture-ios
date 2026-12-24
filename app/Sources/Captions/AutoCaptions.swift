import EngineFFI
import Foundation
import Observation
import SCSpeech

/// Reply of `new_captions_apply`.
nonisolated struct NewCaptions: Codable, Hashable, Sendable {
    /// The recording is being exported, or a camera is being recorded for it: ask again.
    var waiting: Bool
    var count: Int
    /// Its folder now; nil when it was deleted.
    var dir: String?
}

nonisolated protocol NewCaptionsBackend: Sendable {
    /// Nil when the recording needs no captions: deleted, silent, or captioned before.
    func newCaptionsAudio(projectID: String) async throws -> CaptionsAudio?
    func newCaptionsApply(projectID: String, track: String, transcript: Transcript) async throws
        -> NewCaptions
}

extension EngineClient: NewCaptionsBackend {
    /// Off the actor: reading the sound of a long recording takes seconds, and the editor waits
    /// for the actor. It only reads the project and writes the WAV.
    nonisolated func newCaptionsAudio(projectID: String) async throws -> CaptionsAudio? {
        let engine = self.engine
        return try await Task.detached(priority: .utility) {
            let reply = try engine.app(
                action: "new_captions_audio", argsJson: JSONArgs.encode(["project_id": projectID]))
            return try EngineJSON.decode(CaptionsAudio?.self, from: Data(reply.utf8))
        }.value
    }

    func newCaptionsApply(projectID: String, track: String, transcript: Transcript) async throws
        -> NewCaptions
    {
        let args = try EngineJSON.args([
            "project_id": projectID, "track": track, "transcript": transcript,
        ])
        return try EngineJSON.decode(
            NewCaptions.self, from: try app("new_captions_apply", argsJSON: args))
    }
}

/// Captions each new recording by itself in a chosen language (desktop ADR-098, iOS ADR-097).
/// Off at first. Recordings wait in a queue that outlives the app; one that fails is tried once
/// more. A speech model is downloaded only when a language is chosen, never later.
@Observable
final class AutoCaptions {
    struct Outcome: Equatable {
        var dir: String
        var text: String
        var failed: Bool
        private var id = UUID()

        init(dir: String, text: String, failed: Bool) {
            (self.dir, self.text, self.failed) = (dir, text, failed)
        }
    }

    /// The language new recordings are captioned in; nil when off.
    private(set) var locale: String?
    private(set) var languages: [LocaleInfo] = []
    /// How much of a chosen language's model is here while it downloads.
    private(set) var downloading: Double?
    /// The recording being captioned.
    private(set) var makingDir: String?
    private(set) var outcome: Outcome?
    /// Why the last captions or download failed, until one works.
    private(set) var problem: String?

    /// The device is busy recording or exporting: nothing new starts meanwhile.
    @ObservationIgnored var isPaused: () -> Bool = { false }
    /// Whether the camera for the recording in a folder is still to be recorded or refused.
    @ObservationIgnored var awaitsCamera: (String) -> Bool = { _ in false }
    /// A recording has its captions, or will get none.
    @ObservationIgnored var onSettled: () -> Void = {}

    private struct Entry: Codable, Equatable {
        var id: String
        var dir: String
        var tries = 0
    }

    private var queue: [Entry] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(queue), forKey: Self.queueKey) }
    }
    @ObservationIgnored private var worker: Task<Void, Never>?
    private let backend: any NewCaptionsBackend
    private let transcriber: Transcriber?
    private let defaults: UserDefaults
    private let pause: Duration

    static let localeKey = "captions.newRecordings"
    static let queueKey = "captions.newRecordingsQueue"
    static let title = "Caption new recordings"
    static let about =
        "Each new recording with speech gets captions on this device, which you can edit or remove in the editor."
    private static let maxTries = 2

    init(
        backend: any NewCaptionsBackend, transcriber: Transcriber? = CaptionsRecognizers.current(),
        defaults: UserDefaults = .standard, pause: Duration = .seconds(1)
    ) {
        self.backend = backend
        self.transcriber = transcriber
        self.defaults = defaults
        self.pause = pause
        locale = defaults.string(forKey: Self.localeKey)
        let saved = defaults.data(forKey: Self.queueKey)
        queue = (saved.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [])
            .filter { $0.tries < Self.maxTries }
    }

    var supported: Bool { transcriber != nil }

    // MARK: Choosing a language

    func loadLanguages() async {
        guard let transcriber else { return }
        languages = await transcriber.locales()
    }

    /// Nil turns it off. A language whose model is not here is downloaded from Apple first, and
    /// is chosen only once it is.
    func choose(_ id: String?) async {
        guard id != locale, downloading == nil else { return }
        problem = nil
        guard let id else {
            worker?.cancel()
            worker = nil
            makingDir = nil
            locale = nil
            defaults.removeObject(forKey: Self.localeKey)
            queue = []
            onSettled()
            return
        }
        guard let transcriber else { return }
        let wanted = Locale(identifier: id)
        if await transcriber.status(locale: wanted) != .installed {
            downloading = 0
            defer { downloading = nil }
            do {
                try await transcriber.download(locale: wanted) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.downloading != nil else { return }
                        self.downloading = min(max(fraction, 0), 1)
                    }
                }
            } catch {
                problem = CaptionsModel.text(error)
                return
            }
            await loadLanguages()
        }
        locale = id
        defaults.set(id, forKey: Self.localeKey)
    }

    // MARK: New recordings

    /// A recording was saved in `dir`. False when it gets no captions by itself.
    @discardableResult
    func recorded(_ dir: String) -> Bool {
        guard locale != nil, supported,
            let id = LibraryProjectProvider.projectID(URL(fileURLWithPath: dir))
        else { return false }
        queue.removeAll { $0.id == id }
        queue.append(Entry(id: id, dir: dir))
        resume()
        return true
    }

    /// Whether the recording in `dir` still gets its captions.
    func awaits(_ dir: String) -> Bool {
        guard !queue.isEmpty, let id = LibraryProjectProvider.projectID(URL(fileURLWithPath: dir)) else {
            return false
        }
        return queue.contains { $0.id == id }
    }

    func resume() {
        guard worker == nil, locale != nil, supported, !queue.isEmpty else { return }
        worker = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        while !Task.isCancelled, let locale, !queue.isEmpty {
            guard !isPaused(), let next = queue.first(where: { !awaitsCamera($0.dir) }) else {
                try? await Task.sleep(for: pause)
                continue
            }
            await caption(next, locale: locale)
        }
        if !Task.isCancelled { worker = nil }
    }

    private func caption(_ entry: Entry, locale: String) async {
        guard let i = queue.firstIndex(where: { $0.id == entry.id }) else { return }
        // Counted before it starts, so a recording that ends the app is not tried forever.
        queue[i].tries += 1
        let tries = queue[i].tries
        makingDir = entry.dir
        do {
            let made = try await make(entry.id, locale: locale)
            guard !Task.isCancelled else { return }
            problem = nil
            if let made, let dir = made.dir, made.count > 0 {
                outcome = Outcome(
                    dir: dir, text: made.count == 1 ? "Made 1 caption." : "Made \(made.count) captions.",
                    failed: false)
            }
        } catch {
            guard !Task.isCancelled else { return }
            var final = tries >= Self.maxTries
            if case .modelNotInstalled? = error as? TranscriberError { final = true }
            guard final else { return }
            let why = "Captions could not be made. \(CaptionsModel.text(error))"
            problem = why
            outcome = Outcome(dir: entry.dir, text: why, failed: true)
        }
        makingDir = nil
        queue.removeAll { $0.id == entry.id }
        onSettled()
    }

    private func make(_ id: String, locale: String) async throws -> NewCaptions? {
        guard let transcriber else { return nil }
        let wanted = Locale(identifier: locale)
        guard await transcriber.status(locale: wanted) == .installed else {
            throw TranscriberError.modelNotInstalled(locale)
        }
        guard let audio = try await backend.newCaptionsAudio(projectID: id) else { return nil }
        let wav = URL(fileURLWithPath: audio.path)
        defer { try? FileManager.default.removeItem(at: wav) }
        let transcript = try await transcriber.transcribe(wav: wav, locale: wanted)
        while true {
            try Task.checkCancellation()
            let r = try await backend.newCaptionsApply(
                projectID: id, track: audio.track, transcript: transcript)
            if !r.waiting { return r }
            try await Task.sleep(for: pause)
        }
    }
}
