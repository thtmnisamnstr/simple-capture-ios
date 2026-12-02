import XCTest

final class LaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The app starts on the Library with Record, Import and Settings reachable.
    @MainActor
    func testLaunchesToTheLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scFresh", "1"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["library.record"].exists)
        XCTAssertTrue(app.buttons["library.import"].exists)
        XCTAssertTrue(app.buttons["library.settings"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["startup.error"].exists)
    }
}
