import Foundation
import Testing

@testable import SimpleCapture

/// A Library backend that records calls and serves a list the test controls.
actor FakeLibraryBackend: LibraryBackend {
    var items: [ProjectSummary]
    var trashed: [DeletedProject] = []
    var failNext: String?
    private(set) var calls: [String] = []

    init(items: [ProjectSummary]) {
        self.items = items
    }

    func setFailNext(_ text: String?) { failNext = text }

    private func maybeFail() throws {
        if let text = failNext {
            failNext = nil
            throw TestError(text: text)
        }
    }

    struct TestError: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    func library() async throws -> Library {
        calls.append("library")
        return Library(root: "/p", free_bytes: nil, items: items)
    }

    func rename(name: String, title: String) async throws -> String {
        calls.append("rename \(name) -> \(title)")
        try maybeFail()
        guard let i = items.firstIndex(where: { $0.folderName == name }) else {
            throw TestError(text: "gone")
        }
        items[i].title = title
        items[i].dir = "/p/2026-12-01 10.00.00 \(title).sc"
        return items[i].dir
    }

    func duplicate(name: String) async throws -> String {
        calls.append("duplicate \(name)")
        try maybeFail()
        guard var copy = items.first(where: { $0.folderName == name }) else { throw TestError(text: "gone") }
        copy.title += " copy"
        copy.dir = "/p/2026-12-01 10.00.00 \(copy.title).sc"
        items.append(copy)
        return copy.dir
    }

    func trash(name: String) async throws {
        calls.append("trash \(name)")
        try maybeFail()
        trashed += items.filter { $0.folderName == name }.map { DeletedProject(summary: $0, deleted_at_s: 0) }
        items.removeAll { $0.folderName == name }
    }

    func deleted() async throws -> [DeletedProject] { trashed }

    func restore(name: String) async throws {
        try maybeFail()
        items += trashed.filter { $0.summary.folderName == name }.map(\.summary)
        trashed.removeAll { $0.summary.folderName == name }
    }

    func purge(name: String?) async throws {
        try maybeFail()
        trashed.removeAll { name == nil || $0.summary.folderName == name }
    }

    func poster(name: String) async throws -> String {
        calls.append("poster \(name)")
        throw TestError(text: "no poster in tests")
    }
}

enum LibrarySamples {
    static func item(
        _ title: String, created: String = "2026-12-01T10:00:00+00:00", state: ProjectState = .finalized,
        camera: Bool = false, onMac: Bool? = nil, edited: Int64 = 0, duration: Int64? = 6_000_000_000,
        unreadable: String? = nil
    ) -> ProjectSummary {
        ProjectSummary(
            dir: "/p/\(created.prefix(10)) \(title).sc", title: title, created_at: created, state: state,
            duration_ns: duration, edited_ns: edited, bytes: 1000, has_camera: camera, modified_s: 1,
            on_mac: onMac, unreadable: unreadable)
    }

    static let newer = "This recording was made by a newer version of simple-capture."

    static func fixture(_ name: String) throws -> Data {
        let bundle = Bundle(for: MirrorBundleToken.self)
        let url = try #require(bundle.url(forResource: name, withExtension: "json", subdirectory: "fixtures"))
        return try Data(contentsOf: url)
    }
}

@Suite struct LibraryDecodingTests {
    @Test func libraryFixtureDecodesWithBadges() throws {
        let lib = try EngineJSON.decode(Library.self, from: LibrarySamples.fixture("app-library"))
        #expect(lib.free_bytes == nil)
        #expect(lib.items.count == 2)
        let recovered = try #require(lib.items.first { $0.state == .recovered })
        #expect(recovered.title == "Crashed")
        #expect(recovered.folderName == "2026-12-01 09.00.00 Crashed.sc")
        #expect(recovered.recovery?.notes?.count == 1)
        #expect(LibraryBadge.badges(for: recovered) == [.recovered])
        let fine = try #require(lib.items.first { $0.state == .finalized })
        #expect(LibraryBadge.badges(for: fine).isEmpty)
        #expect(fine.on_mac == nil)
    }

    @Test func unreadableFixtureDecodesWithItsReason() throws {
        let lib = try EngineJSON.decode(Library.self, from: LibrarySamples.fixture("app-library-unreadable"))
        let item = try #require(lib.items.first { $0.unreadable != nil })
        #expect(item.unreadable == LibrarySamples.newer)
        #expect(item.title == "2026-12-01 07.00.00 Newer")
        #expect(item.state == .damaged)
        #expect(item.duration_ns == nil)
        #expect(LibraryBadge.badges(for: item) == [.unreadable])
        #expect(lib.items.filter { $0.unreadable == nil }.allSatisfy { LibraryActions.canEdit($0) })
        let fine = try EngineJSON.decode(Library.self, from: LibrarySamples.fixture("app-library"))
        #expect(fine.items.allSatisfy { $0.unreadable == nil })
    }

    @Test func demoReplyIsALibraryItem() throws {
        let item = try EngineJSON.decode(
            ProjectSummary.self, from: LibrarySamples.fixture("app-debug-make-demo"))
        #expect(item.title == "Demo")
        #expect(item.length_ns == 2_000_000_000)
        #expect(LibraryFormat.length(ns: item.length_ns) == "0:02")
    }

    @Test func posterReplyIsAPath() throws {
        let reply = try EngineJSON.decode(PosterReply.self, from: LibrarySamples.fixture("app-poster"))
        #expect(reply.path.hasSuffix("/thumbs/poster-v1.png"))
    }

    @Test func onMacKeyIsReadWhenPresent() throws {
        let json = """
            {"dir":"/p/a.sc","title":"a","created_at":"2026-12-01T10:00:00+00:00","state":"finalized",
             "duration_ns":1,"edited_ns":0,"bytes":1,"has_camera":false,"modified_s":1,"on_mac":true}
            """
        let item = try EngineJSON.decode(ProjectSummary.self, from: json)
        #expect(LibraryBadge.badges(for: item) == [.onMac])
    }
}

@Suite struct LibraryLogicTests {
    @Test func newestFirstWithStableTies() {
        let a = LibrarySamples.item("A", created: "2026-11-30T10:00:00+00:00")
        let b = LibrarySamples.item("B", created: "2026-12-01T09:00:00+00:00")
        let c = LibrarySamples.item("C", created: "2026-12-01T09:00:00+00:00")
        let d = LibrarySamples.item("D", created: "2026-12-01T08:00:00.5+00:00")
        let bad = LibrarySamples.item("X", created: "not a date")
        let sorted = LibraryOrder.newestFirst([a, bad, d, c, b]).map(\.title)
        #expect(sorted == ["B", "C", "D", "A", "X"])
    }

    @Test func badgesFollowStateAndMac() {
        #expect(LibraryBadge.badges(for: LibrarySamples.item("a")) == [])
        #expect(LibraryBadge.badges(for: LibrarySamples.item("a", state: .recording)) == [.recording])
        #expect(LibraryBadge.badges(for: LibrarySamples.item("a", state: .recovered)) == [.recovered])
        #expect(LibraryBadge.badges(for: LibrarySamples.item("a", state: .damaged)) == [.damaged])
        #expect(LibraryBadge.badges(for: LibrarySamples.item("a", onMac: false)) == [])
        #expect(
            LibraryBadge.badges(for: LibrarySamples.item("a", state: .recovered, onMac: true)) == [
                .recovered, .onMac,
            ])
        for badge in LibraryBadge.allCases {
            #expect(!badge.label.isEmpty && !badge.symbol.isEmpty)
        }
        #expect(LibraryBadge.recovered.label == "Recovered")
        #expect(LibraryBadge.onMac.label == "On your Mac")
    }

    @Test func actionsFollowState() {
        #expect(LibraryActions.canEdit(LibrarySamples.item("a")))
        #expect(!LibraryActions.canEdit(LibrarySamples.item("a", state: .recording)))
        #expect(LibraryActions.canAddYourself(LibrarySamples.item("a")))
        #expect(LibraryActions.canAddYourself(LibrarySamples.item("a", state: .recovered)))
        #expect(!LibraryActions.canAddYourself(LibrarySamples.item("a", camera: true)))
        #expect(!LibraryActions.canAddYourself(LibrarySamples.item("a", state: .recording)))
        #expect(!LibraryActions.canAddYourself(LibrarySamples.item("a", state: .damaged)))
        #expect(LibraryActions.canDelete(LibrarySamples.item("a")))
        #expect(!LibraryActions.canDelete(LibrarySamples.item("a", state: .recording)))
        #expect(LibraryActions.tap(LibrarySamples.item("a")) == .open(projectDir: "/p/2026-12-01 a.sc"))
        #expect(LibraryActions.tap(LibrarySamples.item("a", state: .recording)) == .nothing)
    }

    @Test func anUnreadableProjectCanOnlyBeDeletedAndSaysWhy() {
        let item = LibrarySamples.item(
            "2026-12-01 07.00.00 Newer", state: .damaged, duration: nil, unreadable: LibrarySamples.newer)
        #expect(!LibraryActions.canEdit(item))
        #expect(!LibraryActions.canAddYourself(item))
        #expect(LibraryActions.canDelete(item))
        #expect(LibraryActions.tap(item) == .explain(LibrarySamples.newer))
        #expect(LibraryBadge.badges(for: item) == [.unreadable])
        #expect(LibraryBadge.badges(for: item).map(\.label) == ["Can’t Open"])
        let label = LibraryFormat.accessibilityLabel(item)
        #expect(label.hasPrefix("2026-12-01 07.00.00 Newer, "))
        #expect(label.contains("Can’t be opened"))
        #expect(label.hasSuffix(LibrarySamples.newer))
        #expect(!label.contains("Damaged"))
    }

    @Test func renameTitle() {
        #expect(LibraryActions.renameTitle("  Walk  ", current: "Demo") == "Walk")
        #expect(LibraryActions.renameTitle("   ", current: "Demo") == nil)
        #expect(LibraryActions.renameTitle("Demo", current: "Demo") == nil)
        #expect(LibraryActions.renameTitle(String(repeating: "x", count: 150), current: "Demo")?.count == 100)
    }

    @Test(arguments: [
        (Int64(0), "0:00"), (6_000_000_000, "0:06"), (59_999_999_999, "0:59"), (754_000_000_000, "12:34"),
        (3_723_000_000_000, "1:02:03"), (-5, "0:00"),
    ])
    func length(_ ns: Int64, _ text: String) {
        #expect(LibraryFormat.length(ns: ns) == text)
    }

    @Test func lengthUsesTheEditWhenThereIsOne() {
        #expect(LibrarySamples.item("a", edited: 0, duration: 9_000_000_000).length_ns == 9_000_000_000)
        #expect(
            LibrarySamples.item("a", edited: 4_000_000_000, duration: 9_000_000_000).length_ns
                == 4_000_000_000)
        #expect(LibrarySamples.item("a", edited: 0, duration: nil).length_ns == 0)
    }

    @Test func spokenLength() {
        #expect(LibraryFormat.spokenLength(ns: 6_000_000_000).contains("6"))
        #expect(LibraryFormat.spokenLength(ns: 0) == "0 seconds")
    }

    @Test func whenLabel() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US")
        let now = try #require(LibraryFormat.date("2026-12-01T18:00:00Z"))
        let today = LibraryFormat.when("2026-12-01T10:00:00+00:00", now: now, calendar: cal, locale: locale)
        let yesterday = LibraryFormat.when("2026-11-30T23:59:00Z", now: now, calendar: cal, locale: locale)
        let older = LibraryFormat.when("2026-11-02T08:05:00Z", now: now, calendar: cal, locale: locale)
        #expect(today.hasPrefix("Today ") && today.contains("10:00"))
        #expect(yesterday.hasPrefix("Yesterday ") && yesterday.contains("11:59"))
        #expect(older.hasPrefix("Nov 2, 2026 ") && older.contains("8:05"))
        #expect(LibraryFormat.when("garbage", now: now) == "garbage")
        var item = ProjectSummary(
            dir: "/p/A.sc", title: "A", created_at: "garbage", state: .finalized, duration_ns: 1,
            edited_ns: 1,
            bytes: 48_000_000, has_camera: false, modified_s: 0)
        #expect(
            LibraryFormat.detail(item, now: now) == "garbage \u{00B7} 48 MB", "the Mac's date \u{00B7} size")
        item.bytes = 0
        #expect(LibraryFormat.detail(item, now: now).hasPrefix("garbage \u{00B7} "))
    }

    @Test func accessibilityLabelSaysEverything() {
        let item = LibrarySamples.item("Walk", state: .recovered, onMac: true)
        let label = LibraryFormat.accessibilityLabel(item)
        #expect(label.hasPrefix("Walk, "))
        #expect(label.contains("Recovered") && label.contains("On your Mac"))
    }

    @Test func posterKeyChangesWithTheProject() {
        let a = LibrarySamples.item("a")
        var b = a
        b.modified_s += 1
        var c = a
        c.state = .recovered
        #expect(PosterCache.key(for: a) != PosterCache.key(for: b))
        #expect(PosterCache.key(for: a) != PosterCache.key(for: c))
        #expect(PosterCache.key(for: a) == PosterCache.key(for: a))
    }
}

@MainActor
@Suite struct LibraryModelTests {
    @Test func loadSortsAndMarksLoaded() async {
        let backend = FakeLibraryBackend(items: [
            LibrarySamples.item("Old", created: "2026-11-01T10:00:00Z"),
            LibrarySamples.item("New", created: "2026-12-01T10:00:00Z"),
        ])
        let model = LibraryModel(backend: backend)
        #expect(!model.loaded)
        await model.load()
        #expect(model.loaded)
        #expect(model.items.map(\.title) == ["New", "Old"])
        #expect(model.error == nil)
    }

    @Test func renameSendsTheFolderNameAndReloads() async {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo")])
        let model = LibraryModel(backend: backend)
        await model.load()
        let ok = await model.rename(model.items[0], to: " Walk ")
        #expect(ok)
        #expect(model.items.map(\.title) == ["Walk"])
        let calls = await backend.calls
        #expect(calls == ["library", "rename 2026-12-01 Demo.sc -> Walk", "library"])
    }

    @Test func duplicateSendsTheFolderNameAndReloads() async {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo")])
        let model = LibraryModel(backend: backend)
        await model.load()
        #expect(await model.duplicate(model.items[0]))
        #expect(Set(model.items.map(\.title)) == ["Demo", "Demo copy"])
        #expect(await backend.calls == ["library", "duplicate 2026-12-01 Demo.sc", "library"])
        await backend.setFailNext("no room")
        #expect(await model.duplicate(model.items[0]) == false)
        #expect(model.error == "no room")
    }

    @Test func renameToTheSameTitleDoesNothing() async {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo")])
        let model = LibraryModel(backend: backend)
        await model.load()
        #expect(await model.rename(model.items[0], to: "Demo"))
        #expect(await backend.calls == ["library"])
    }

    @Test func deleteRemovesTheProject() async {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo"), LibrarySamples.item("Keep")])
        let model = LibraryModel(backend: backend)
        await model.load()
        let demo = model.items.first { $0.title == "Demo" }!
        #expect(await model.delete(demo))
        #expect(model.items.map(\.title) == ["Keep"])
        #expect(await backend.calls.contains("trash 2026-12-01 Demo.sc"))
        #expect(model.deletedCount == 1)
    }

    @Test func whatWentWrongInRecentlyDeletedStaysOnScreen() async throws {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo")])
        try await backend.trash(name: LibrarySamples.item("Demo").folderName)
        let model = RecentlyDeletedModel(backend: backend)
        await model.load()
        let item = try #require(model.items.first)
        await backend.setFailNext("no room")
        await model.restore(item)
        #expect(model.error == "no room" && model.items == [item])
        await backend.setFailNext("in use")
        await model.purge(item)
        #expect(model.error == "in use" && model.items == [item])
        await model.restore(item)
        #expect(model.error == nil && model.items.isEmpty)
    }

    @Test func anUnreadableProjectIsListedAndDeleted() async {
        let broken = LibrarySamples.item(
            "Broken", state: .damaged, duration: nil, unreadable: LibrarySamples.newer)
        let backend = FakeLibraryBackend(items: [broken, LibrarySamples.item("Keep")])
        let model = LibraryModel(backend: backend)
        await model.load()
        #expect(model.items.compactMap(\.unreadable) == [LibrarySamples.newer])
        #expect(await model.delete(broken))
        #expect(model.items.map(\.title) == ["Keep"])
        #expect(await backend.calls.contains("trash 2026-12-01 Broken.sc"))
    }

    @Test func noPosterIsAskedForAnUnreadableProject() async {
        let broken = LibrarySamples.item(
            "Broken", state: .damaged, duration: nil, unreadable: LibrarySamples.newer)
        let backend = FakeLibraryBackend(items: [broken])
        #expect(await PosterCache().poster(for: broken, backend: backend) == nil)
        #expect(await backend.calls.isEmpty)
    }

    @Test func failuresShowTheEngineText() async {
        let backend = FakeLibraryBackend(items: [LibrarySamples.item("Demo")])
        let model = LibraryModel(backend: backend)
        await model.load()
        await backend.setFailNext("This recording is still in progress.")
        #expect(!(await model.delete(model.items[0])))
        #expect(model.error == "This recording is still in progress.")
        #expect(model.items.count == 1)
        await model.load()
        #expect(model.error == nil)
    }

    @Test func noEngineBackendFailsWithTheReason() async {
        let model = LibraryModel(backend: NoEngineLibraryBackend(reason: "disk full"))
        await model.load()
        #expect(model.loaded)
        #expect(model.error == "disk full")
        #expect(model.items.isEmpty)
    }
}
