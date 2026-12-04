import Foundation
import Testing
import UIKit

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
