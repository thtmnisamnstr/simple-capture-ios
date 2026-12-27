import EngineFFI
import Foundation

/// The one owner of the Rust `Engine` and the open `EditorSession` (docs/PLAN.md D.5). Every FFI
/// call goes through this actor, except `seek`, `resize` and `setActive`, which are safe from the
/// main thread and go through the nonisolated accessors below.
actor EngineClient {
    nonisolated let engine: Engine
    nonisolated let events: EngineEventSink
    private var session: EditorSession?
    private var sessionDir: String?

    init(paths: AppPaths, appVersion: String) throws {
        let sink = EngineEventSink()
        sink.subscribe { name, json in EngineEventHub.shared.post(name: name, json: json) }
        let cfg = EngineConfig(
            projectsDir: paths.projects.path,
            dataDir: paths.data.path,
            fontsDir: paths.fonts.path,
            voiceDir: paths.voice.path,
            tmpDir: paths.tmp.path,
            appVersion: appVersion
        )
        self.events = sink
        self.engine = try Engine(cfg: cfg, events: sink)
    }

    // MARK: app-level actions

    func app(_ action: String, _ args: [String: Any] = [:]) throws -> Data {
        let reply = try engine.app(action: action, argsJson: JSONArgs.encode(args))
        return Data(reply.utf8)
    }

    /// `app` with arguments that are already JSON text (`EngineArgs`).
    func app(_ action: String, argsJSON: String) throws -> Data {
        Data(try engine.app(action: action, argsJson: argsJSON).utf8)
    }

    func appDecoded<T: Decodable>(_ action: String, _ args: [String: Any] = [:], as: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: app(action, args))
    }

    // MARK: recording

    func recordingBegin(specJSON: String) throws -> String {
        try engine.recordingBegin(specJson: specJSON)
    }

    func recordingFinish(dir: String, resultJSON: String) throws -> String {
        try engine.recordingFinish(dir: dir, resultJson: resultJSON)
    }

    func recordingDiscard(dir: String) throws {
        try engine.recordingDiscard(dir: dir)
    }

    func addTracks(dir: String, specJSON: String) throws -> String {
        try engine.addTracks(dir: dir, specJson: specJSON)
    }

    // MARK: editor session

    /// Opens `dir` in the editor, closing any other open session first.
    func openEditor(dir: String) throws -> EditorSession {
        if let s = session {
            if sessionDir == dir { return s }
            try? s.close()
        }
        let s = try engine.openEditor(dir: dir)
        session = s
        sessionDir = dir
        return s
    }

    func closeEditor() {
        try? session?.close()
        session = nil
        sessionDir = nil
    }

    var openSessionDir: String? { sessionDir }

    func editor(_ action: String, _ args: [String: Any] = [:]) throws -> Data {
        guard let s = session else { throw EngineClientError.noSession }
        let reply = try s.call(action: action, argsJson: JSONArgs.encode(args))
        return Data(reply.utf8)
    }

    func editorRaw(_ action: String, argsJSON: String) throws -> Data {
        guard let s = session else { throw EngineClientError.noSession }
        return Data(try s.call(action: action, argsJson: argsJSON).utf8)
    }

    /// Beside the actor, so the editor keeps going: only for long reads that don't hold the session.
    func editorAside(_ action: String, argsJSON: String = EngineArgs.none) async throws -> Data {
        guard let s = session else { throw EngineClientError.noSession }
        return try await Task.detached(priority: .userInitiated) {
            Data(try s.call(action: action, argsJson: argsJSON).utf8)
        }.value
    }

    /// `rangeJSON`: `[from, to]` on the timeline, or `null` for all of it.
    func startExport(settingsJSON: String, rangeJSON: String = "null", outPath: String) throws -> ExportRun {
        guard let s = session else { throw EngineClientError.noSession }
        return try s.startExport(settingsJson: settingsJSON, rangeJson: rangeJSON, outPath: outPath)
    }

    /// The files go in a folder of their own in `outDir`.
    func startSeparateExport(settingsJSON: String, rangeJSON: String, outDir: String) throws
        -> SeparateExport
    {
        guard let s = session else { throw EngineClientError.noSession }
        return try s.startSeparateExport(settingsJson: settingsJSON, rangeJson: rangeJSON, outDir: outDir)
    }

    func audioReset() {
        session?.audioReset()
    }

    // MARK: main-thread-safe calls (D.5)

    nonisolated func setActive(_ active: Bool) {
        engine.setActive(active: active)
    }

    nonisolated func memoryWarning() {
        engine.memoryWarning()
    }
}

enum EngineClientError: LocalizedError {
    case noSession

    var errorDescription: String? {
        switch self {
        case .noSession: "No project is open in the editor."
        }
    }
}

/// JSON encoding of `[String: Any]` argument objects for the engine's `args_json`.
nonisolated enum JSONArgs {
    static func encode(_ args: [String: Any]) -> String {
        guard !args.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// User-facing text for an error from the engine: the desktop's English (`ScError.Message`)
/// rather than UniFFI's `String(reflecting:)` description, else the system's text.
nonisolated enum EngineErrorText {
    static func of(_ error: any Error) -> String {
        if case .Message(let text) = error as? ScError { return text }
        return error.localizedDescription
    }
}
