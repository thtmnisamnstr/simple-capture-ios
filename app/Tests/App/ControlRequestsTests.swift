import Foundation
import Testing

@testable import SimpleCapture

/// ADR-064: the Record control and the Live Activity's Stop open Record with the system sheet.
@MainActor
struct ControlRequestsTests {
    @Test func theRecordLinkOpensRecordWithTheSheet() {
        let c = ControlRequests()
        #expect(c.handle(SimpleCaptureLinks.record))
        #expect(c.takeOpenSheet())
        #expect(!c.takeOpenSheet(), "read once")
        #expect(QuickActions.shared.pending == .recordScreen)
        QuickActions.shared.pending = nil
        #expect(!c.handle(URL(fileURLWithPath: "/tmp/x.sc")), "files are not links")
    }

    /// ADR-078: a copy's activity keeps its start time, and every update goes stale a minute
    /// later, so a suspended copy shows as paused.
    @Test func copyUpdatesKeepTheStartAndGoStale() {
        var clock = CopyActivityClock()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let first = clock.content(title: "Sending", fraction: nil, now: t0)
        #expect(first.state.startedAt == t0)
        #expect(first.state.progress == 0)
        #expect(first.staleDate == t0.addingTimeInterval(60))
        let later = clock.content(title: "Sending", fraction: 0.5, now: t0.addingTimeInterval(42))
        #expect(later.state.startedAt == t0, "the start stays the activity's first")
        #expect(later.state.progress == 0.5)
        #expect(later.staleDate == t0.addingTimeInterval(102))
        clock.reset()
        let next = clock.content(title: "Copying", fraction: 0.1, now: t0.addingTimeInterval(500))
        #expect(next.state.startedAt == t0.addingTimeInterval(500), "a new copy starts its own time")
    }

    @Test func theRecordControlIsNotOfferedInShortcuts() {
        #expect(!OpenRecordIntent.isDiscoverable)
        #expect(OpenRecordIntent.openAppWhenRun)
    }
}
