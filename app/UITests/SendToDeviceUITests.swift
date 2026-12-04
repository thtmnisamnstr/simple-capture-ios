import XCTest

/// ADR-061: a Library project's menu offers Send to Device…, which lists paired devices (none
/// in a fresh simulator) and offers to turn copying on.
final class SendToDeviceUITests: XCTestCase {
    @MainActor
    func testSendToDeviceFromTheLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scFresh", "1", "-scDemo", "1", "-scLinkLoopback", "0"]
        app.launch()
        let demo = app.descendants(matching: .any)["library.item.Demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 120))
        demo.press(forDuration: 2.0)
        let send = app.buttons.matching(identifier: "Send to Device…")
        XCTAssertTrue(send.firstMatch.waitForExistence(timeout: 15))
        try XCTUnwrap(send.allElementsBoundByIndex.first { $0.isHittable }).tap()
        XCTAssertTrue(app.descendants(matching: .any)["send-no-devices"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["send-turn-on"].exists, "copying starts off")
        try Audit.run(app, "Send to Device")
        app.buttons["send-done"].tap()
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
    }
}
