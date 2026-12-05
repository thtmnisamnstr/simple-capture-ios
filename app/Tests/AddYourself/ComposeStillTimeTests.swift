import Testing

@testable import SimpleCapture

/// ADR-084 follow-up: the composing frame starts past simple-capture's own Record screen.
@Suite struct ComposeStillTimeTests {
    @Test func theFrameStartsAThirdOfTheWayIntoLongerClips() {
        #expect(AddYourselfModel.defaultStillNs(durationNs: 30_000_000_000) == 10_000_000_000)
        #expect(AddYourselfModel.defaultStillNs(durationNs: 4_000_000_000) == 2_000_000_000)
        #expect(AddYourselfModel.defaultStillNs(durationNs: 0) == 0)
    }
}
