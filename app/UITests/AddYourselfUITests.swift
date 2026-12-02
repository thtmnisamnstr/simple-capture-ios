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
}
