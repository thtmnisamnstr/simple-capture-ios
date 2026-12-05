import XCTest

/// docs/PLAN.md M7.4 in the simulator: Add Yourself on the demo project (reached with
/// `-scScreen add-yourself -scDemo 1`), recording with the synthetic source.
final class AddYourselfUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testConfirmThenRecordAddsYourself() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "add-yourself", "-scDemo", "1"]
        app.launch()
        let start = app.buttons["add-yourself-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 60), "the confirm step comes first")
        XCTAssertTrue(app.staticTexts["This can't be undone."].exists)
        XCTAssertTrue(app.descendants(matching: .any)["add-yourself-headphones"].exists)
        XCTAssertGreaterThanOrEqual(start.frame.height, 44)
        start.tap()
        let stop = app.buttons["add-yourself-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["add-yourself-status"].exists)
        // The demo clip is 6 s; the take ends by itself and the screen goes away.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: stop)
        waitForExpectations(timeout: 30)
        expectation(for: gone, evaluatedWith: app.descendants(matching: .any)["add-yourself-saving"])
        waitForExpectations(timeout: 30)
        XCTAssertFalse(app.descendants(matching: .any)["add-yourself-error"].exists)
    }

    /// The editor's debug state (`m4-state`, CameraFrameSoundDebug) once the project is loaded.
    @MainActor
    private func editorState(_ app: XCUIApplication) -> String {
        let state = app.descendants(matching: .any)["m4-state"]
        XCTAssertTrue(state.waitForExistence(timeout: 300), "the editor never opened")
        let loaded = NSPredicate(format: "value CONTAINS 'linked='")
        expectation(for: loaded, evaluatedWith: state)
        waitForExpectations(timeout: 300)
        return state.value as? String ?? ""
    }

    /// ADR-077: after a Screen + Camera "right after" recording the editor opens once the camera
    /// is added, showing it at once (it used to open first and show the camera 15-30 s later).
    @MainActor
    func testAnArrivalOpensTheEditorWithTheCamera() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "add-yourself-arrival", "-scDemo", "1", "-scFresh", "1", "-scNoAnimations", "1",
        ]
        app.launch()
        let start = app.buttons["add-yourself-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        XCTAssertFalse(
            app.descendants(matching: .any)["m4-state"].exists, "no editor under Add Yourself")
        start.tap()
        let stop = app.buttons["add-yourself-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: stop)
        waitForExpectations(timeout: 30)
        let value = editorState(app)
        XCTAssertTrue(value.contains("cam=1 "), "the camera is there when the editor opens: \(value)")
    }

    /// ADR-077: cancelling Add Yourself after a recording still opens the editor on it.
    @MainActor
    func testCancellingAnArrivalOpensTheRecording() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "add-yourself-arrival", "-scDemo", "1", "-scFresh", "1", "-scNoAnimations", "1",
        ]
        app.launch()
        let cancel = app.buttons["add-yourself-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 60))
        cancel.tap()
        let value = editorState(app)
        XCTAssertTrue(value.contains("cam=0"), "the recording alone: \(value)")
    }
}
