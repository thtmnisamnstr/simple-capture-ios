import XCTest

/// docs/PLAN.md M6.3: the export sheet on the demo project, end to end through the engine and the
/// writers. `-scExportTo tmp` sends the finished file to the app's temporary folder, so no Photos
/// prompt or Files picker is needed.
final class ExportSheetUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testExportTheDemoProjectAndSeeTheSuccessMessage() throws {
        let app = XCUIApplication()
        // A fresh Library: another test may have reshaped an existing Demo's frame.
        app.launchArguments = ["-scScreen", "export", "-scDemo", "1", "-scExportTo", "tmp", "-scFresh", "1"]
        app.launch()

        let start = app.buttons["export-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 90), "the sheet opens once the demo project exists")
        XCTAssertTrue(
            app.staticTexts["export-estimate"].waitForExistence(timeout: 60), "an estimate is shown")
        XCTAssertTrue(app.segmentedControls["export-format"].exists || app.buttons["export-format"].exists)
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: start)
        waitForExpectations(timeout: 60)
        app.buttons["export-size"].tap()
        let small = app.buttons["480p"]
        XCTAssertTrue(small.waitForExistence(timeout: 10), "the size menu lists 480p")
        small.tap()
        expectation(
            for: NSPredicate(format: "label CONTAINS ' by 480 pixels'"),
            evaluatedWith: app.staticTexts["export-estimate"])
        waitForExpectations(timeout: 30)
        expectation(for: enabled, evaluatedWith: start)
        waitForExpectations(timeout: 60)
        start.tap()

        let success = app.staticTexts["export-success"]
        XCTAssertTrue(success.waitForExistence(timeout: 400), "the export finishes")
        XCTAssertTrue(success.label.hasPrefix("Saved to "), success.label)
        XCTAssertTrue(
            success.label.hasSuffix(".mp4") || success.label.hasSuffix(".mov")
                || success.label.hasSuffix(".gif"))

        app.buttons["export-done"].tap()
        XCTAssertTrue(success.waitForNonExistence(timeout: 10), "Done closes the sheet")
        XCTAssertFalse(app.buttons["export-start"].exists)
    }

    @MainActor
    func testProgressStateHasCancelAndTheKeepOpenNote() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "export", "-scDemo", "1", "-scExportPhase", "progress"]
        app.launch()
        let cancel = app.buttons["export-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 90))
        let progress = app.progressIndicators["export-progress"]
        XCTAssertTrue(progress.exists)
        XCTAssertTrue(
            (progress.value as? String ?? "").contains("Exporting 45%"),
            "\(String(describing: progress.value))")
        XCTAssertTrue(
            app.staticTexts[
                "Keep simple-capture open until the export finishes. The screen stays on meanwhile."
            ]
            .exists)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
    }
}
