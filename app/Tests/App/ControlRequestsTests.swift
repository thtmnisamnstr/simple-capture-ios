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

    @Test func theRecordControlIsNotOfferedInShortcuts() {
        #expect(!OpenRecordIntent.isDiscoverable)
        #expect(OpenRecordIntent.openAppWhenRun)
    }
}
