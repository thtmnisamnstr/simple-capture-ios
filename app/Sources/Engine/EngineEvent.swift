import Foundation

/// A log line from Rust (`engine-log`). Lenient on purpose: every key is optional, so a change in
/// how Rust formats log lines never drops one (docs/adr-drafts/mirrors-engine-log.md).
nonisolated struct EngineLog: Hashable, Sendable {
    /// `error`, `warn`, `info`, `debug` or `trace`.
    var level: String
    var target: String?
    var message: String
}

nonisolated extension EngineLog: Codable {
    enum CodingKeys: String, CodingKey { case level, target, message }

    init(from decoder: any Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            self = EngineLog(level: "info", target: nil, message: text)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self = EngineLog(
            level: try c.decodeIfPresent(String.self, forKey: .level) ?? "info",
            target: try c.decodeIfPresent(String.self, forKey: .target),
            message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(level, forKey: .level)
        try c.encodeIfPresent(target, forKey: .target)
        try c.encode(message, forKey: .message)
    }
}

/// An event from Rust, decoded from the `(name, json)` pair `EngineEvents.on_event` delivers.
/// Names and payloads are the desktop's (docs/PLAN.md G.2).
nonisolated enum EngineEvent: Hashable, Sendable {
    case editorOpen(EditorOpen)
    case editorDoc(DocUpdate)
    case editorPlayhead(EditorPlayhead)
    case editorFrame(EditorFrame)
    case editorMedia(EditorMedia)
    case exportState(ExportStateDto)
    case exportProgress(ExportProgressDto)
    case libraryChanged
    case projectRenamed(ProjectRenamed)
    case engineLog(EngineLog)
    /// An event name this build does not know; the payload is kept as plain JSON.
    case other(name: String, payload: JSONValue)

    nonisolated enum Name {
        static let editorOpen = "editor-open"
        static let editorDoc = "editor-doc"
        static let editorPlayhead = "editor-playhead"
        static let editorFrame = "editor-frame"
        static let editorMedia = "editor-media"
        static let exportState = "export-state"
        static let exportProgress = "export-progress"
        static let libraryChanged = "library-changed"
        static let projectRenamed = "project-renamed"
        static let engineLog = "engine-log"
    }

    var name: String {
        switch self {
        case .editorOpen: Name.editorOpen
        case .editorDoc: Name.editorDoc
        case .editorPlayhead: Name.editorPlayhead
        case .editorFrame: Name.editorFrame
        case .editorMedia: Name.editorMedia
        case .exportState: Name.exportState
        case .exportProgress: Name.exportProgress
        case .libraryChanged: Name.libraryChanged
        case .projectRenamed: Name.projectRenamed
        case .engineLog: Name.engineLog
        case .other(let name, _): name
        }
    }

    /// Decodes one event. Throws when the payload does not match the event's shape.
    static func decode(name: String, json: String, strict: Bool = false) throws -> EngineEvent {
        let data = Data(json.utf8)
        func d<T: Decodable>(_ t: T.Type) throws -> T { try EngineJSON.decode(t, from: data, strict: strict) }
        switch name {
        case Name.editorOpen: return .editorOpen(try d(EditorOpen.self))
        case Name.editorDoc: return .editorDoc(try d(DocUpdate.self))
        case Name.editorPlayhead: return .editorPlayhead(try d(EditorPlayhead.self))
        case Name.editorFrame: return .editorFrame(try d(EditorFrame.self))
        case Name.editorMedia: return .editorMedia(try d(EditorMedia.self))
        case Name.exportState: return .exportState(try d(ExportStateDto.self))
        case Name.exportProgress: return .exportProgress(try d(ExportProgressDto.self))
        case Name.libraryChanged:
            _ = try d(JSONValue.self)
            return .libraryChanged
        case Name.projectRenamed: return .projectRenamed(try d(ProjectRenamed.self))
        case Name.engineLog: return .engineLog(try d(EngineLog.self))
        default: return .other(name: name, payload: try d(JSONValue.self))
        }
    }
}
