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

    /// ADR-084: the bubble is placed on the recording's first frame before recording, and the
    /// editor opens with it there.
    @MainActor
    func testPlaceTheBubbleThenRecord() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "add-yourself", "-scDemo", "1", "-scFresh", "1", "-scNoAnimations", "1",
        ]
        app.launch()
        let bubble = app.descendants(matching: .any)["add-yourself-bubble"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 60), "the composing step shows the bubble")
        let canvas = app.descendants(matching: .any)["add-yourself-canvas"]
        XCTAssertTrue(canvas.exists)
        XCTAssertTrue((bubble.value as? String ?? "").hasPrefix("Bottom right"), "\(bubble.value ?? "")")
        bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.2,
                thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)))
        let topLeft = NSPredicate(format: "value BEGINSWITH 'Top left'")
        expectation(for: topLeft, evaluatedWith: bubble)
        waitForExpectations(timeout: 10)
        app.buttons["add-yourself-start"].tap()
        let stop = app.buttons["add-yourself-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        XCTAssertTrue(canvas.exists, "the clip plays in the composed frame")
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: stop)
        waitForExpectations(timeout: 30)
        let value = editorState(app)
        func number(_ key: String) -> Double {
            value.split(separator: " ").first { $0.hasPrefix("\(key)=") }
                .flatMap { Double($0.dropFirst(key.count + 1)) } ?? -1
        }
        XCTAssertTrue(value.contains("cam=1 "), value)
        XCTAssertTrue(number("cam_cx") >= 0 && number("cam_cx") < 0.34, "placed left: \(value)")
        XCTAssertTrue(number("cam_cy") >= 0 && number("cam_cy") < 0.34, "placed at the top: \(value)")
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
