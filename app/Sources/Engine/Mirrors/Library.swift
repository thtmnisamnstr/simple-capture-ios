import Foundation

// The Library (`app` actions `library`, `library_item`, `library_rename`), ported from
// engine/ui/src/lib/appinfo.ts and checked against engine/app/src/library.rs and dto.rs.

nonisolated enum ProjectState: String, Codable, Hashable, Sendable, CaseIterable {
    case recording
    case finalized
    case recovered
    case damaged
}

nonisolated struct RecoveryDrop: Codable, Hashable, Sendable {
    var track_id: String? = nil
    var segment_id: String? = nil
    var reason: String? = nil
}

/// What crash recovery dropped and noted (`recording.extra["recovery"]`).
nonisolated struct RecoveryInfo: Codable, Hashable, Sendable {
    var dropped: [RecoveryDrop]? = nil
    var notes: [String]? = nil
}

/// One project in the Library (desktop `ProjectSummary`, TypeScript `LibraryItem`).
nonisolated struct ProjectSummary: Codable, Hashable, Sendable, Identifiable {
    var dir: String
    var title: String
    /// RFC 3339.
    var created_at: String
    var state: ProjectState
    var duration_ns: Int64?
    /// Length of the edited timeline; 0 before any edit.
    var edited_ns: Int64
    var bytes: Int64
    var has_camera: Bool
    var has_sound: Bool? = nil
    /// Its main picture came from a camera.
    var camera_main: Bool? = nil
    var modified_s: Int64
    var recovery: RecoveryInfo? = nil
    /// True once a Mac copied this project over the device link (`done`, docs/PLAN.md G.5). No
    /// engine writes it before M9; absent means "not known to be on a Mac".
    var on_mac: Bool? = nil
    /// Why the folder's project.json can't be read (damaged, or made by a newer version). Such a
    /// project is listed so it can be deleted; it cannot be opened, renamed or exported.
    var unreadable: String? = nil

    var id: String { dir }

    /// The folder's name, which the `library_*` actions take as `name`.
    var folderName: String { (dir as NSString).lastPathComponent }

    /// Edited length when there is one, else the recording's length.
    var length_ns: Int64 { edited_ns > 0 ? edited_ns : (duration_ns ?? 0) }
}

/// Reply of `library`.
nonisolated struct Library: Codable, Hashable, Sendable {
    var root: String
    var free_bytes: Int64?
    var items: [ProjectSummary]
}

/// One item of `library_deleted` (ADR-067): a project in Recently Deleted and when it went there.
nonisolated struct DeletedProject: Decodable, Hashable, Sendable, Identifiable {
    var summary: ProjectSummary
    var deleted_at_s: Int64

    var id: String { summary.dir }
    var deletedAt: Date { Date(timeIntervalSince1970: TimeInterval(deleted_at_s)) }

    init(summary: ProjectSummary, deleted_at_s: Int64) {
        self.summary = summary
        self.deleted_at_s = deleted_at_s
    }

    private enum CodingKeys: String, CodingKey { case deleted_at_s }

    init(from decoder: any Decoder) throws {
        summary = try ProjectSummary(from: decoder)
        deleted_at_s = try decoder.container(keyedBy: CodingKeys.self).decode(
            Int64.self, forKey: .deleted_at_s)
    }
}

/// Reply of `library_deleted`.
nonisolated struct DeletedProjects: Decodable, Hashable, Sendable {
    var items: [DeletedProject]
}

/// Reply of `library_rename` (the folder moves to follow the title).
nonisolated struct LibraryRenameResult: Codable, Hashable, Sendable {
    var dir: String
}

/// `library_land` (ADR-059): where a project a Mac sent went.
nonisolated struct LibraryLandResult: Codable, Hashable, Sendable {
    var dir: String
    var name: String
    var already: Bool
    /// The copy got a fresh id because the Library has another project with its id.
    var fresh_id: Bool? = nil
}

/// Another device's copy of a project next to the one here (sc_core::edited::Other, desktop
/// ADR-114).
nonisolated enum OtherCopy: String, Codable, Hashable, Sendable {
    case same, newer, older, both

    /// What a list of the other copies says, in the desktop's words; nil when there is nothing to say.
    var text: String? {
        switch self {
        case .same: nil
        case .newer: "Changed later than the copy in your Library"
        case .older: "Older than the copy in your Library"
        case .both: "This and the copy in your Library were each changed"
        }
    }
}

/// `library_land_back` (desktop ADR-096): where a project sent back to this device went. Only
/// `in_use` is there when the original is open here.
nonisolated struct LibraryLandBackResult: Codable, Hashable, Sendable {
    var in_use: Bool
    var name: String? = nil
    var already: Bool? = nil
    var replaced: Bool? = nil
    /// The replaced project's `rev` now.
    var rev: String? = nil
    /// Why it landed as a copy: `changed` or `gone`.
    var kept: String? = nil
}

nonisolated enum RecoveryOutcome: String, Codable, Hashable, Sendable, CaseIterable {
    case recovered
    case damaged
    case alreadyFinal = "already_final"
    case locked
    case notAProject = "not_a_project"
}

/// One project the start-up recovery scan looked at (desktop dto.rs `recovery`).
nonisolated struct RecoveryReport: Codable, Hashable, Sendable {
    var dir: String
    var outcome: RecoveryOutcome
    var segments: Int
    var dropped_segments: [String]
    var notes: [String]
}

/// Reply of `poster`: a 480 px wide PNG of the composed picture, `<dir>/thumbs/poster-v1.png`.
nonisolated struct PosterReply: Codable, Hashable, Sendable {
    var path: String
}

/// The `project-renamed` event (`library_rename`, and the editor's `rename`).
nonisolated struct ProjectRenamed: Codable, Hashable, Sendable {
    var from: String
    var to: String
    var title: String
}
