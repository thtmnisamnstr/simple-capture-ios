import XCTest

/// ADR-071: Record for This Mac, driven by the `-scCaptureFake` scripted Mac (no network): the
/// phone offers its microphone, then follows the Mac through connected, ready, recording,
/// paused, sending and done.
final class CaptureForMacUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func waitForStatus(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 20) {
        let status = app.descendants(matching: .any)["capture-status"].firstMatch
        let found = NSPredicate(format: "label CONTAINS %@", text)
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: found, evaluatedWith: status)], timeout: timeout),
            .completed,
            "status \"\(text)\" (was \"\(status.exists ? status.label : "missing")\")")
    }

    @MainActor
    func testMicForMacFollowsTheMacFromWaitingToDone() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scCaptureFake", "flow"]
        app.launch()
        let mic = app.switches["capture-mic"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout: 60))
        if (mic.value as? String) != "1" { mic.switches.firstMatch.tap() }
        let camera = app.switches["capture-camera"].firstMatch
        if (camera.value as? String) == "1" { camera.switches.firstMatch.tap() }
        app.buttons["capture-start"].tap()

        waitForStatus(app, containing: "in the Mac's Camera or Microphone menu", timeout: 10)
        waitForStatus(app, containing: "Connected to Test Mac")
        waitForStatus(app, containing: "Ready")
        waitForStatus(app, containing: "Recording")
        XCTAssertTrue(app.buttons["capture-stop"].exists, "the phone can stop its part")
        waitForStatus(app, containing: "Paused")
        waitForStatus(app, containing: "Recording")
        waitForStatus(app, containing: "Sending to Test Mac", timeout: 30)
        waitForStatus(app, containing: "Done", timeout: 40)
        XCTAssertFalse(
            app.descendants(matching: .any)["capture-row"].exists, "a merged capture is not listed")

        app.buttons["capture-finish"].tap()
        XCTAssertTrue(app.buttons["capture-start"].waitForExistence(timeout: 10))
    }
}
