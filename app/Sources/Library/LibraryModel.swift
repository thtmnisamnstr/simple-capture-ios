import Foundation
import Observation

/// What the Library needs from the engine (`Engine.app` library actions, docs/FFI.md). The app
/// uses `EngineLibraryBackend`; unit tests use a fake.
nonisolated protocol LibraryBackend: Sendable {
    func library() async throws -> Library
    /// `library_rename`: returns the folder after the move.
    func rename(name: String, title: String) async throws -> String
    /// `library_trash`: moves the folder to Recently Deleted (ADR-067).
    func trash(name: String) async throws
    /// `library_deleted`: what is in Recently Deleted, most recently deleted first.
    func deleted() async throws -> [DeletedProject]
    /// `library_restore`: puts a deleted project back in the Library.
    func restore(name: String) async throws
    /// `library_purge`: deletes one (or, with nil, every) deleted project for good.
    func purge(name: String?) async throws
    /// `poster`: the path of the poster PNG.
    func poster(name: String) async throws -> String
    /// `library_land`: moves a project another device sent into the Library, by the Mac's
    /// landing rule (ADR-059, desktop ADR-084).
    func land(staged: String, deviceID: String?, rev: String?) async throws -> LibraryLandResult
    /// `library_land_back` (desktop ADR-096): a project sent back takes its original's place, unless
    /// that is one of the `busy` folders.
    func landBack(staged: String, deviceID: String?, rev: String, busy: [String]) async throws
        -> LibraryLandBackResult
    /// `library_based_on`: the copy `name` replaced project `projectID` elsewhere, now at `rev`;
    /// `editedAt` is when the version that was sent was last changed.
    func basedOn(name: String, projectID: String, rev: String, editedAt: Int64?) async throws
    /// `library_duplicate` (desktop ADR-115): returns the copy's folder.
    func duplicate(name: String) async throws -> String
    /// `library_edits`: when each project was last changed, by folder name (desktop ADR-114).
    func edits() async throws -> [String: ProjectEdit]
    /// `library_edit`: the same for one project; nil when the version that saved it doesn't say.
    func edit(name: String) async throws -> ProjectEdit?
    /// `library_compare`: other devices' copies next to the ones here; nil where that can't be told.
    func compare(_ copies: [CopyElsewhere]) async throws -> [OtherCopy?]
    /// `library_nearest`: the folder of the copy here to open for a project another device has open.
    func nearest(projectID: String, edited: ProjectEdit?, folder: String) async throws -> String?
}

/// Another device's copy, to compare with the nearest one here, or with the one in folder `name`.
nonisolated struct CopyElsewhere: Encodable, Sendable {
    var id: String
    var name: String? = nil
    var edited: ProjectEdit?
}

extension LibraryBackend {
    func land(staged: String, deviceID: String?, rev: String?) async throws -> LibraryLandResult {
        throw CocoaError(.featureUnsupported)
    }
    func landBack(staged: String, deviceID: String?, rev: String, busy: [String]) async throws
        -> LibraryLandBackResult
    {
        throw CocoaError(.featureUnsupported)
    }
    func basedOn(name: String, projectID: String, rev: String, editedAt: Int64?) async throws {
        throw CocoaError(.featureUnsupported)
    }
    func duplicate(name: String) async throws -> String { throw CocoaError(.featureUnsupported) }
    func edits() async throws -> [String: ProjectEdit] { [:] }
    func edit(name: String) async throws -> ProjectEdit? { nil }
    func compare(_ copies: [CopyElsewhere]) async throws -> [OtherCopy?] { copies.map { _ in nil } }
    func nearest(projectID: String, edited: ProjectEdit?, folder: String) async throws -> String? { nil }
    func deleted() async throws -> [DeletedProject] { [] }
    func restore(name: String) async throws { throw CocoaError(.featureUnsupported) }
    func purge(name: String?) async throws { throw CocoaError(.featureUnsupported) }
}

nonisolated struct EngineLibraryBackend: LibraryBackend {
    let client: EngineClient

    func library() async throws -> Library {
        let data = try await client.app("library", argsJSON: EngineArgs.none)
        return try EngineJSON.decode(Library.self, from: data)
    }

    func rename(name: String, title: String) async throws -> String {
        let data = try await client.app(
            "library_rename", argsJSON: EngineArgs.libraryRename(name: name, title: title))
        return try EngineJSON.decode(LibraryRenameResult.self, from: data).dir
    }

    func trash(name: String) async throws {
        _ = try await client.app("library_trash", argsJSON: EngineArgs.named(name))
    }

    func deleted() async throws -> [DeletedProject] {
        let data = try await client.app("library_deleted", argsJSON: EngineArgs.none)
        return try EngineJSON.decode(DeletedProjects.self, from: data).items
    }

    func restore(name: String) async throws {
        _ = try await client.app("library_restore", argsJSON: EngineArgs.named(name))
    }

    func purge(name: String?) async throws {
        let args = try name.map(EngineArgs.named) ?? EngineArgs.none
        _ = try await client.app("library_purge", argsJSON: args)
    }

    func land(staged: String, deviceID: String?, rev: String?) async throws -> LibraryLandResult {
        let data = try await client.app(
            "library_land", argsJSON: EngineArgs.libraryLand(staged: staged, deviceID: deviceID, rev: rev))
        return try EngineJSON.decode(LibraryLandResult.self, from: data)
    }

    func landBack(staged: String, deviceID: String?, rev: String, busy: [String]) async throws
        -> LibraryLandBackResult
    {
        let data = try await client.app(
            "library_land_back",
            argsJSON: EngineArgs.libraryLandBack(staged: staged, deviceID: deviceID, rev: rev, busy: busy))
        return try EngineJSON.decode(LibraryLandBackResult.self, from: data)
    }

    func basedOn(name: String, projectID: String, rev: String, editedAt: Int64?) async throws {
        _ = try await client.app(
            "library_based_on",
            argsJSON: EngineArgs.libraryBasedOn(
                name: name, projectID: projectID, rev: rev, editedAt: editedAt))
    }

    func duplicate(name: String) async throws -> String {
        let data = try await client.app("library_duplicate", argsJSON: EngineArgs.named(name))
        return try EngineJSON.decode(LibraryRenameResult.self, from: data).dir
    }

    func edits() async throws -> [String: ProjectEdit] {
        try EngineJSON.decode(
            [String: ProjectEdit].self, from: try await client.app("library_edits", argsJSON: EngineArgs.none)
        )
    }

    func edit(name: String) async throws -> ProjectEdit? {
        let data = try await client.app("library_edit", argsJSON: EngineArgs.named(name))
        return try EngineJSON.decode(ProjectEdit?.self, from: data)
    }

    func compare(_ copies: [CopyElsewhere]) async throws -> [OtherCopy?] {
        guard copies.contains(where: { $0.edited != nil }) else { return copies.map { _ in nil } }
        let data = try await client.app("library_compare", argsJSON: EngineJSON.args(["items": copies]))
        return try EngineJSON.decode([OtherCopy?].self, from: data)
    }

    func nearest(projectID: String, edited: ProjectEdit?, folder: String) async throws -> String? {
        let data = try await client.app(
            "library_nearest",
            argsJSON: EngineArgs.libraryNearest(projectID: projectID, edited: edited, folder: folder))
        return try EngineJSON.decode(String?.self, from: data)
    }

    func poster(name: String) async throws -> String {
        let data = try await client.app("poster", argsJSON: EngineArgs.named(name))
        return try EngineJSON.decode(PosterReply.self, from: data).path
    }
}

/// Used when the engine did not start; the app shows the startup error instead of the Library.
nonisolated struct NoEngineLibraryBackend: LibraryBackend {
    var reason: String?

    struct Unavailable: LocalizedError {
        var errorDescription: String?
    }

    private var failure: Unavailable { Unavailable(errorDescription: reason ?? "The engine did not start.") }

    func library() async throws -> Library { throw failure }
    func rename(name: String, title: String) async throws -> String { throw failure }
    func trash(name: String) async throws { throw failure }
    func poster(name: String) async throws -> String { throw failure }
}

/// The Library's ordering (desktop `sortItems(…, 'newest')`, engine/ui/src/lib/appinfo.ts).
/// How the Library is sorted (the Mac's Library sorts, ADR-063).
nonisolated enum LibrarySort: String, CaseIterable, Sendable {
    case newest, oldest, longest, largest, name

    var title: String {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .longest: "Longest First"
        case .largest: "Largest First"
        case .name: "Name"
        }
    }

    /// `items` sorted, and filtered by `query` (title, case- and accent-insensitive).
    func apply(_ items: [ProjectSummary], query: String) -> [ProjectSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let found =
            q.isEmpty
            ? items
            : items.filter {
                $0.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        let newest = LibraryOrder.newestFirst(found)
        switch self {
        case .newest: return newest
        case .oldest: return newest.reversed()
        case .longest: return newest.sorted { $0.length_ns > $1.length_ns }
        case .largest: return newest.sorted { $0.bytes > $1.bytes }
        case .name: return newest.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

nonisolated enum LibraryOrder {
    /// Newest `created_at` first; ties by folder path so the order is stable.
    static func newestFirst(_ items: [ProjectSummary]) -> [ProjectSummary] {
        items.map { (item: $0, date: LibraryFormat.date($0.created_at)) }
            .sorted { a, b in
                switch (a.date, b.date) {
                case (let x?, let y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default:
                    if a.item.created_at != b.item.created_at { return a.item.created_at > b.item.created_at }
                    return a.item.dir < b.item.dir
                }
            }
            .map(\.item)
    }
}

/// A badge on a Library poster. Each has a text label and a symbol, never colour alone.
nonisolated enum LibraryBadge: String, Hashable, Sendable, CaseIterable, Identifiable {
    case recording
    case recovered
    case damaged
    case unreadable
    case onMac

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recording: "Recording"
        case .recovered: "Recovered"
        case .damaged: "Damaged"
        case .unreadable: "Can’t Open"
        case .onMac: "On your Mac"
        }
    }

    var symbol: String {
        switch self {
        case .recording: "record.circle"
        case .recovered: "arrow.counterclockwise.circle"
        case .damaged: "exclamationmark.triangle"
        case .unreadable: "nosign"
        case .onMac: "laptopcomputer"
        }
    }

    /// The badges for a project, in display order. The state badges follow the desktop Library
    /// ("Recording", "Recovered", "Damaged", "Can’t Open"); "On your Mac" shows only when the
    /// summary says so.
    static func badges(for item: ProjectSummary) -> [LibraryBadge] {
        var out: [LibraryBadge] = []
        if item.unreadable != nil {
            out.append(.unreadable)
        } else {
            switch item.state {
            case .recording: out.append(.recording)
            case .recovered: out.append(.recovered)
            case .damaged: out.append(.damaged)
            case .finalized: break
            }
        }
        if item.on_mac == true { out.append(.onMac) }
        return out
    }
}

/// What a tap on a Library item does.
nonisolated enum LibraryTap: Equatable, Sendable {
    case open(projectDir: String)
    /// The project can't be opened: say why.
    case explain(String)
    case nothing
}

/// What the Library may do with a project.
nonisolated enum LibraryActions {
    /// A take still being written, or a folder whose project.json can't be read, cannot be
    /// opened, renamed or exported (desktop `isEditable`).
    static func canEdit(_ item: ProjectSummary) -> Bool { item.unreadable == nil && item.state != .recording }

    /// Everything but a take still being written can be deleted (desktop `trashable`).
    static func canDelete(_ item: ProjectSummary) -> Bool {
        item.unreadable != nil || item.state != .recording
    }

    static func tap(_ item: ProjectSummary) -> LibraryTap {
        if let reason = item.unreadable { return .explain(reason) }
        return canEdit(item) ? .open(projectDir: item.dir) : .nothing
    }

    /// "Add yourself afterward" needs a project without a camera track (docs/FFI_RECORDING.md
    /// `add_tracks` preconditions).
    static func canAddYourself(_ item: ProjectSummary) -> Bool {
        canEdit(item) && item.state != .damaged && !item.has_camera
    }

    /// The desktop's rename field allows 100 characters.
    static let maxTitleLength = 100

    /// The title to send for `draft`, or nil when nothing should change.
    static func renameTitle(_ draft: String, current: String) -> String? {
        let t = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTitleLength))
        return t.isEmpty || t == current ? nil : t
    }
}

/// Select mode's picked projects (ADR-082), by folder, as in Photos and Files.
nonisolated struct LibrarySelection: Equatable, Sendable {
    private(set) var dirs: Set<String> = []

    var count: Int { dirs.count }
    func contains(_ item: ProjectSummary) -> Bool { dirs.contains(item.dir) }

    mutating func toggle(_ item: ProjectSummary) {
        if dirs.remove(item.dir) == nil { dirs.insert(item.dir) }
    }

    /// Selects every project shown, or clears when all of them already are.
    mutating func toggleAll(_ shown: [ProjectSummary]) {
        let all = Set(shown.map(\.dir))
        dirs = all.isSubset(of: dirs) && !all.isEmpty ? [] : all
    }

    mutating func clear() { dirs = [] }

    /// Forgets projects that left the list (deleted here or elsewhere, or renamed).
    mutating func keep(only items: [ProjectSummary]) {
        dirs.formIntersection(items.map(\.dir))
    }

    func allSelected(_ shown: [ProjectSummary]) -> Bool {
        !shown.isEmpty && Set(shown.map(\.dir)).isSubset(of: dirs)
    }

    /// The selected projects, in the order the Library shows them.
    func items(in list: [ProjectSummary]) -> [ProjectSummary] { list.filter { dirs.contains($0.dir) } }

    /// What Share and Send to Device take: projects that can be opened.
    static func shareable(_ items: [ProjectSummary]) -> [ProjectSummary] {
        items.filter(LibraryActions.canEdit)
    }

    /// What Delete takes: everything but a take still being written.
    static func deletable(_ items: [ProjectSummary]) -> [ProjectSummary] {
        items.filter(LibraryActions.canDelete)
    }

    /// The navigation title while selecting.
    static func title(count: Int) -> String {
        switch count {
        case 0: "Select Projects"
        case 1: "1 Project Selected"
        default: "\(count) Projects Selected"
        }
    }

    /// The question before deleting.
    static func deleteTitle(_ items: [ProjectSummary]) -> String {
        items.count == 1 ? "Delete \u{201C}\(items[0].title)\u{201D}?" : "Delete \(items.count) Projects?"
    }
}

/// Text for lengths and dates, ported from the desktop's `formatElapsed` and `whenLabel`.
nonisolated enum LibraryFormat {
    /// `0:06`, `12:34`, `1:02:03`.
    static func length(ns: Int64) -> String {
        let total = max(0, ns / 1_000_000_000)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 { return "\(h):\(m < 10 ? "0\(m)" : "\(m)"):\(ss)" }
        return "\(m):\(ss)"
    }

    /// The length for VoiceOver: "6 seconds", "1 minute, 2 seconds".
    static func spokenLength(ns: Int64) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.allowedUnits = [.hour, .minute, .second]
        f.zeroFormattingBehavior = .dropAll
        let seconds = TimeInterval(max(0, ns / 1_000_000_000))
        return seconds < 1 ? "0 seconds" : (f.string(from: seconds) ?? length(ns: ns))
    }

    /// RFC 3339 → Date (with or without fractional seconds).
    static func date(_ rfc3339: String) -> Date? {
        plainDate.date(from: rfc3339) ?? fractionalDate.date(from: rfc3339)
    }

    // ISO8601DateFormatter is documented as thread-safe.
    nonisolated(unsafe) private static let plainDate = dateFormatter([.withInternetDateTime])
    nonisolated(unsafe) private static let fractionalDate = dateFormatter([
        .withInternetDateTime, .withFractionalSeconds,
    ])

    private static func dateFormatter(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = options
        return f
    }

    /// The card's second line, as the Mac's: "Today 10:00 · 48 MB" (desktop Library.svelte).
    static func detail(_ item: ProjectSummary, now: Date = Date()) -> String {
        let size = ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)
        return "\(when(item.created_at, now: now)) \u{00B7} \(size)"
    }

    /// "Today 10:00", "Yesterday 10:00", or "Dec 1, 2026 10:00" (desktop `whenLabel`).
    static func when(
        _ rfc3339: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let d = date(rfc3339) else { return rfc3339 }
        let time = DateFormatter()
        time.locale = locale
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        let t = time.string(from: d)
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)
            ).day
            ?? 0
        if days == 0 { return "Today \(t)" }
        if days == 1 { return "Yesterday \(t)" }
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = calendar.timeZone
        day.dateStyle = .medium
        day.timeStyle = .none
        return "\(day.string(from: d)) \(t)"
    }

    /// The VoiceOver label of a Library item.
    static func accessibilityLabel(_ item: ProjectSummary, now: Date = Date()) -> String {
        if let reason = item.unreadable {
            let parts = [item.title, when(item.created_at, now: now), "Can’t be opened", reason]
            return parts.joined(separator: ", ")
        }
        var parts = [item.title, spokenLength(ns: item.length_ns), when(item.created_at, now: now)]
        parts += LibraryBadge.badges(for: item).map(\.label)
        return parts.joined(separator: ", ")
    }
}

/// The Library screen's state: the projects, newest first, and the actions on them.
@Observable
final class LibraryModel {
    private(set) var items: [ProjectSummary] = []
    /// False until the first load finished (the empty state waits for it).
    private(set) var loaded = false
    /// The last error, shown above the grid until the next successful action.
    var error: String?
    private(set) var busy = false
    /// How many projects are in Recently Deleted (the Library shows a row for them).
    private(set) var deletedCount = 0

    let backend: any LibraryBackend
    private var generation = 0

    init(backend: any LibraryBackend) {
        self.backend = backend
    }

    /// Reloads the list. Overlapping loads are fine: only the newest one's result is kept.
    func load() async {
        generation += 1
        let mine = generation
        do {
            let lib = try await backend.library()
            let bin = (try? await backend.deleted().count) ?? 0
            guard mine == generation else { return }
            items = LibraryOrder.newestFirst(lib.items)
            deletedCount = bin
            error = nil
        } catch {
            guard mine == generation else { return }
            self.error = Self.message(error)
        }
        loaded = true
    }

    /// Renames `item` to `draft` (trimmed). Returns false when it failed.
    @discardableResult
    func rename(_ item: ProjectSummary, to draft: String) async -> Bool {
        guard let title = LibraryActions.renameTitle(draft, current: item.title) else { return true }
        return await run { try await self.backend.rename(name: item.folderName, title: title) }
    }

    /// Copies `item` as a project of its own (desktop ADR-115). Returns false when it failed.
    @discardableResult
    func duplicate(_ item: ProjectSummary) async -> Bool {
        await run { try await self.backend.duplicate(name: item.folderName) }
    }

    /// Moves `item` to Recently Deleted (the screen asks first). Returns false when it failed.
    @discardableResult
    func delete(_ item: ProjectSummary) async -> Bool {
        let ok = await run { try await self.backend.trash(name: item.folderName) }
        if ok { items.removeAll { $0.dir == item.dir } }
        return ok
    }

    /// Moves several projects to Recently Deleted (Select mode; the screen asks first), then
    /// reloads once. Returns false when one failed; the ones before it are deleted.
    @discardableResult
    func delete(_ many: [ProjectSummary]) async -> Bool {
        let names = many.map(\.folderName)
        return await run {
            for name in names { try await self.backend.trash(name: name) }
        }
    }

    private func run(_ action: @escaping () async throws -> some Sendable) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            _ = try await action()
            error = nil
            await load()
            return true
        } catch {
            let text = Self.message(error)
            await load()
            self.error = text
            return false
        }
    }

    static func message(_ error: any Error) -> String { EngineErrorText.of(error) }
}
