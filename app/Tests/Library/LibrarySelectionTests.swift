import Foundation
import Testing

@testable import SimpleCapture

/// ADR-082: Select mode picks projects and acts on several at once, as Photos and Files do.
@MainActor
@Suite struct LibrarySelectionTests {
    let a = LibrarySamples.item("A", created: "2026-12-03T10:00:00Z")
    let b = LibrarySamples.item("B", created: "2026-12-02T10:00:00Z")
    let rec = LibrarySamples.item("Rec", created: "2026-12-01T10:00:00Z", state: .recording)
    let bad = LibrarySamples.item("Bad", created: "2026-11-30T10:00:00Z", unreadable: LibrarySamples.newer)

    @Test func tapsPickAndUnpick() {
        var s = LibrarySelection()
        s.toggle(a)
        s.toggle(b)
        #expect(s.count == 2 && s.contains(a) && s.contains(b))
        s.toggle(a)
        #expect(s.count == 1 && !s.contains(a))
        // In the Library's order, whatever order they were picked in.
        s.toggle(a)
        #expect(s.items(in: [a, b, rec]).map(\.title) == ["A", "B"])
    }

    @Test func selectAllThenDeselectAll() {
        var s = LibrarySelection()
        s.toggle(a)
        #expect(!s.allSelected([a, b]))
        s.toggleAll([a, b])
        #expect(s.allSelected([a, b]) && s.count == 2)
        s.toggleAll([a, b])
        #expect(s.count == 0)
        s.toggleAll([])
        #expect(s.count == 0 && !s.allSelected([]))
    }

    @Test func projectsThatLeaveTheListAreForgotten() {
        var s = LibrarySelection()
        s.toggleAll([a, b, rec])
        s.keep(only: [b])
        #expect(s.items(in: [a, b, rec]).map(\.title) == ["B"])
    }

    /// Share and Send take projects that can be opened; Delete takes all but a take still being
    /// written (the single-project menu's rules).
    @Test func eachActionTakesWhatItCan() {
        let all = [a, rec, bad]
        #expect(LibrarySelection.shareable(all).map(\.title) == ["A"])
        #expect(LibrarySelection.deletable(all).map(\.title) == ["A", "Bad"])
    }

    @Test func wording() {
        #expect(LibrarySelection.title(count: 0) == "Select Projects")
        #expect(LibrarySelection.title(count: 1) == "1 Project Selected")
        #expect(LibrarySelection.title(count: 3) == "3 Projects Selected")
        #expect(LibrarySelection.deleteTitle([a]) == "Delete \u{201C}A\u{201D}?")
        #expect(LibrarySelection.deleteTitle([a, b]) == "Delete 2 Projects?")
        let one = SendItem.projects([.init(dir: a.dir, title: "A")])
        let two = SendItem.projects([.init(dir: a.dir, title: "A"), .init(dir: b.dir, title: "B")])
        #expect(one.heading == "Send \u{201C}A\u{201D} to")
        #expect(two.heading == "Send 2 projects to")
        #expect(two.shareURLs.map(\.path) == [a.dir, b.dir])
        #expect(one.id != two.id)
    }

    @Test func deletingSeveralMovesEachToRecentlyDeletedAndReloadsOnce() async {
        let backend = FakeLibraryBackend(items: [a, b, LibrarySamples.item("Keep")])
        let model = LibraryModel(backend: backend)
        await model.load()
        #expect(await model.delete([a, b]))
        #expect(model.items.map(\.title) == ["Keep"])
        #expect(
            await backend.calls == [
                "library", "trash 2026-12-03 A.sc", "trash 2026-12-02 B.sc", "library",
            ])
    }

    @Test func aFailureStopsAndSaysWhy() async {
        let backend = FakeLibraryBackend(items: [a, b])
        let model = LibraryModel(backend: backend)
        await model.load()
        await backend.setFailNext("disk full")
        #expect(!(await model.delete([a, b])))
        #expect(model.error == "disk full")
        #expect(model.items.count == 2)
    }
}
