import Testing

@testable import SimpleCapture

@Suite struct ReceivedNoticeTests {
    @Test func onlyANewArrivalMakesANotice() {
        #expect(
            ReceivedNotice(.received(name: "Demo.mp4", project: false, already: false))
                == ReceivedNotice(name: "Demo.mp4", project: false))
        #expect(ReceivedNotice(.received(name: "Demo", project: true, already: true)) == nil)
        // The next connection moves the status on; that is not a reason to hide the notice.
        #expect(ReceivedNotice(.connected) == nil)
        #expect(ReceivedNotice(nil) == nil)
    }
}
