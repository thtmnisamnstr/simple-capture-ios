import Testing

@testable import SimpleCapture

@MainActor @Suite struct ScreenAwakeTests {
    @Test func theScreenSleepsOnlyWhenNothingHoldsIt() {
        let awake = ScreenAwake()
        var applied: [Bool] = []
        awake.apply = { applied.append($0) }
        awake.set("export", true)
        awake.set("copy", true)
        // A copy that finishes must not let the screen sleep mid-export.
        awake.set("copy", false)
        #expect(applied.last == true)
        awake.set("export", false)
        #expect(applied.last == false)
        #expect(awake.holders.isEmpty)
    }
}
