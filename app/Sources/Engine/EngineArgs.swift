import Foundation

/// Argument objects for `Engine.app(action, args_json)` and `EditorSession.call(action,
/// args_json)`, in the shapes the desktop dispatchers read (engine/app/src/editor.rs, about.rs,
/// exports.rs). Each returns JSON text; times are whole nanoseconds.
nonisolated enum EngineArgs {
    static let none = "{}"

    // MARK: app

    static func named(_ name: String) throws -> String {
        try EngineJSON.args(["name": name])
    }

    static func libraryRename(name: String, title: String) throws -> String {
        try EngineJSON.args(["name": name, "title": title])
    }

    /// `library_land` (desktop ADR-084): `deviceID` and `rev` become `imported_from`; without a
    /// `rev` the engine hashes the staged files.
    static func libraryLand(staged: String, deviceID: String?, rev: String?) throws -> String {
        try EngineJSON.args(["staged": staged, "device_id": deviceID, "rev": rev])
    }

    static func libraryLandBack(staged: String, deviceID: String?, rev: String, busy: [String]) throws
        -> String
    {
        try EngineJSON.args(["staged": staged, "device_id": deviceID, "rev": rev, "busy": busy])
    }

    static func libraryNearest(projectID: String, edited: ProjectEdit?, folder: String) throws -> String {
        try EngineJSON.args(["project_id": projectID, "edited": edited, "folder": folder])
    }

    static func libraryBasedOn(name: String, projectID: String, rev: String, editedAt: Int64?) throws
        -> String
    {
        try EngineJSON.args(["name": name, "project_id": projectID, "rev": rev, "edited_at": editedAt])
    }

    static func exportPresetSave(name: String, settings: ExportSettings) throws -> String {
        try EngineJSON.args(["name": name, "settings": settings])
    }

    // MARK: editor session

    /// `coalesce`: edits with the same key merge into one undo step (a drag).
    static func edit(_ op: EditOp, coalesce: String? = nil) throws -> String {
        try EngineJSON.args(["op": op, "coalesce": coalesce])
    }

    static func copy(_ range: Selection) throws -> String {
        try EngineJSON.args(["range": range])
    }

    static func cut(_ range: Selection) throws -> String {
        try EngineJSON.args(["range": range])
    }

    static func paste(at tl_ns: Int64) throws -> String {
        try EngineJSON.args(["at_tl_ns": tl_ns])
    }

    static func play(from tl_ns: Int64? = nil) throws -> String {
        try EngineJSON.args(["from_tl_ns": tl_ns])
    }

    static func silences(threshold_db: Double?, min_ms: Int64, pad_ms: Int64? = nil) throws -> String {
        try EngineJSON.args(["threshold_db": threshold_db, "min_ms": min_ms, "pad_ms": pad_ms])
    }

    static func rename(title: String) throws -> String {
        try EngineJSON.args(["title": title])
    }

    /// `background_image`, `add_picture` and `add_asset`.
    static func picture(path: String) throws -> String {
        try EngineJSON.args(["path": path])
    }

    /// `sticker_picture`, `effect_sound`, `add_sticker` and `add_effect`.
    static func effect(id: String) throws -> String {
        try EngineJSON.args(["id": id])
    }

    static func looksStrip(_ source: EffectStore.LookSource) throws -> String {
        switch source {
        case .asset(let file): return try EngineJSON.args(["asset": file])
        case .lane(let lane, let stepMs, let index):
            let name =
                switch lane {
                case .screen: "screen"
                case .camera: "camera"
                case .take(let id): id
                }
            return try EngineJSON.args(["lane": name, "step_ms": stepMs, "index": index])
        }
    }

    /// `video`: the pictures of the file at `path`, upright, as this device records them.
    static func video(path: String, video: String, name: String, at tl_ns: Int64) throws -> String {
        try EngineJSON.args(["path": path, "video": video, "name": name, "at_tl_ns": tl_ns])
    }

    static func music(path: String, name: String) throws -> String {
        try EngineJSON.args(["path": path, "name": name])
    }

    /// `speech_look`.
    static func speechLook(_ asked: SpeechAsked) throws -> String {
        try EngineJSON.args(["asked": asked])
    }

    static func speechListen(_ asked: SpeechAsked, line: Int) throws -> String {
        try EngineJSON.args(["asked": asked, "line": line])
    }

    /// `instead`: the speech track this takes the place of.
    static func speechAdd(_ asked: SpeechAsked, instead: String?, atMarkers: Bool, captions: Bool) throws
        -> String
    {
        try EngineJSON.args([
            "asked": asked, "instead": instead, "at_markers": atMarkers, "captions": captions,
        ])
    }

    /// `name`: the other recording's folder in the Library.
    static func recording(name: String, part: JoinPart, at tl_ns: Int64) throws -> String {
        try EngineJSON.args(["name": name, "part": part, "at_tl_ns": tl_ns])
    }

    /// `range`: only this part of the timeline (desktop ADR-112); nil is all of it.
    static func exportEstimate(_ settings: ExportSettings, range: TimeSpanNs? = nil) throws -> String {
        try EngineJSON.args(["settings": settings, "range": range])
    }

    static func exportFrame(at tl_ns: Int64) throws -> String {
        try EngineJSON.args(["tl_ns": tl_ns])
    }
}
