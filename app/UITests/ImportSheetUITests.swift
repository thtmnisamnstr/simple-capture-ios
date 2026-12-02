import XCTest

/// docs/PLAN.md M7.2: the Import sheet (reached with `-scScreen import`) offers the two choices.
final class ImportSheetUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testImportSheetShowsBothChoices() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "import"]
        app.launch()
        let screen = app.buttons["import-choice-screen-recording"]
        let video = app.buttons["import-choice-video"]
        XCTAssertTrue(screen.waitForExistence(timeout: 20))
        XCTAssertTrue(video.exists)
        XCTAssertTrue(screen.label.contains("Screen recording"))
        XCTAssertTrue(video.label.contains("Video"))
        XCTAssertGreaterThanOrEqual(screen.frame.height, 44)
        XCTAssertGreaterThanOrEqual(video.frame.height, 44)
        XCTAssertTrue(app.buttons["import-close"].exists)
    }

    @MainActor
    func testImportSheetFitsTheLargestText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "import", "-scTextSize", "xxxl"]
        app.launch()
        XCTAssertTrue(app.buttons["import-choice-screen-recording"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["import-choice-video"].exists)
    }
}
