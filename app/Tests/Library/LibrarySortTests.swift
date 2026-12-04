import CoreSpotlight
import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import SimpleCapture

/// ADR-063: the Library's search and sorts (the Mac's sorts), and Quick Action routing.
struct LibrarySortTests {
    func item(_ title: String, _ date: String, length: Int64, bytes: Int64) -> ProjectSummary {
        ProjectSummary(
            dir: "/p/\(title).sc", title: title, created_at: date, state: .finalized, duration_ns: length,
            edited_ns: 0, bytes: bytes, has_camera: false, modified_s: 0)
    }

    var items: [ProjectSummary] {
        [
            item("Walk", "2026-12-01T09:00:00Z", length: 30, bytes: 500),
            item("Café tour", "2026-12-03T09:00:00Z", length: 10, bytes: 900),
            item("bug repro", "2026-12-02T09:00:00Z", length: 60, bytes: 100),
        ]
    }

    @Test func sorts() {
        #expect(
            LibrarySort.newest.apply(items, query: "").map(\.title) == ["Café tour", "bug repro", "Walk"])
        #expect(
            LibrarySort.oldest.apply(items, query: "").map(\.title) == ["Walk", "bug repro", "Café tour"])
        #expect(
            LibrarySort.longest.apply(items, query: "").map(\.title) == ["bug repro", "Walk", "Café tour"])
        #expect(
            LibrarySort.largest.apply(items, query: "").map(\.title) == ["Café tour", "Walk", "bug repro"])
        #expect(LibrarySort.name.apply(items, query: "").map(\.title) == ["bug repro", "Café tour", "Walk"])
    }

    @Test func searchIgnoresCaseAndAccents() {
        #expect(LibrarySort.newest.apply(items, query: "cafe").map(\.title) == ["Café tour"])
        #expect(LibrarySort.newest.apply(items, query: "  BUG ").map(\.title) == ["bug repro"])
        #expect(LibrarySort.newest.apply(items, query: "nothing").isEmpty)
    }

    @MainActor
    @Test func quickActionsRoute() {
        let router = AppRouter()
        let actions = QuickActions()
        #expect(
            actions.handle(
                UIApplicationShortcutItem(type: "com.simplecapture.import", localizedTitle: "Import")))
        actions.route(router)
        #expect(router.sheet == .importer)
        #expect(actions.pending == nil)
        #expect(!actions.handle(UIApplicationShortcutItem(type: "other", localizedTitle: "x")))
        actions.pending = .devices
        actions.route(router)
        #expect(router.sheet == .link)
    }
}

/// ADR-063: Spotlight results and drag and drop helpers.
@MainActor
struct SpotlightAndDropTests {
    @Test func aSpotlightResultNamesTheProjectFolder() {
        let a = NSUserActivity(activityType: CSSearchableItemActionType)
        a.userInfo = [CSSearchableItemActivityIdentifier: "2026-12-01 09.30.00 Walk.sc"]
        #expect(ProjectIndex.folderName(from: a) == "2026-12-01 09.30.00 Walk.sc")
        #expect(ProjectIndex.folderName(from: NSUserActivity(activityType: "other")) == nil)
    }

    @Test func aDroppedFileIsCopiedSomewhereOfOurs() throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent(
            "drop-\(UUID().uuidString).mov")
        try Data([1, 2, 3]).write(to: src)
        let copy = try DroppedItem.copy(src)
        #expect(copy != src)
        #expect(try Data(contentsOf: copy) == Data([1, 2, 3]))
        #expect(copy.lastPathComponent == src.lastPathComponent)
    }

    @Test func theProjectTypeIsAPackage() {
        #expect(UTType.simpleCaptureProject.conforms(to: .package))
    }
}
