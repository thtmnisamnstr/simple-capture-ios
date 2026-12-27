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

    /// Desktop ADR-125: the screen, the camera and each sound as files of their own.
    @MainActor
    func testExportSeparateFiles() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "export", "-scDemo", "camera", "-scExportTo", "tmp", "-scFresh", "1",
        ]
        app.launch()
        let start = app.buttons["export-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 90), "the sheet opens once the demo project exists")
        let separate = app.segmentedControls["export-separate"].buttons["Separate Files"]
        for _ in 0..<6 where !separate.isHittable { app.swipeUp(velocity: .slow) }
        separate.tap()
        let files = app.staticTexts["export-separate-files"]
        XCTAssertTrue(files.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(files.label.contains("Screen.mp4") && files.label.contains("Camera.mp4"), files.label)
        XCTAssertTrue(files.label.contains(".wav"), files.label)
        openSizes(app)
        let small = app.buttons["480p"]
        XCTAssertTrue(small.waitForExistence(timeout: 10), "the size menu lists 480p")
        small.tap()
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 60)
        start.tap()
        let success = app.staticTexts["export-success"]
        XCTAssertTrue(success.waitForExistence(timeout: 400), "the export finishes")
        XCTAssertTrue(success.label.hasPrefix("Saved to "), success.label)
        app.buttons["export-done"].tap()
        XCTAssertTrue(success.waitForNonExistence(timeout: 10), "Done closes the sheet")
    }

    /// iOS ADR-114: an app's shortcut sets the shape and size of this export, says when the video
    /// is too long for it, and can give the project the same frame.
    @MainActor
    func testAnAppsShortcutShapesTheExportAndTheCoverGoesAlong() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "editor", "-scDemo", "camera", "-scExportTo", "tmp", "-scFresh", "1",
            "-scNoAnimations",
            "1",
        ]
        app.launch()
        let open = app.buttons["editor-export"]
        XCTAssertTrue(open.waitForExistence(timeout: 120))
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: open)
        waitForExpectations(timeout: 60)
        open.tap()
        let start = app.buttons["export-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        let made = app.buttons["export-made-for"]
        for place in ["Instagram Reels", "YouTube Shorts", "YouTube", "TikTok"] {
            made.tap()
            let item = app.buttons[place].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), place)
            item.tap()
            expectation(for: NSPredicate(format: "value CONTAINS %@", place), evaluatedWith: made)
            waitForExpectations(timeout: 10)
        }
        let estimate = app.staticTexts["export-estimate"]
        expectation(for: NSPredicate(format: "label CONTAINS '1080 by 1920'"), evaluatedWith: estimate)
        waitForExpectations(timeout: 60)
        let note = app.staticTexts["export-frame-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        attach(app, "export-tiktok")
        app.buttons["export-switch-frame"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 30), "the project has the frame now")

        let frame = app.buttons["export-cover-frame"]
        for _ in 0..<8 where !frame.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(app.staticTexts["export-cover-name"].label.hasSuffix("Chosen by the app"))
        frame.tap()
        expectation(
            for: NSPredicate(format: "label CONTAINS 'The frame at'"),
            evaluatedWith: app.staticTexts["export-cover-name"])
        waitForExpectations(timeout: 20)
        let beside = app.switches["export-cover-file"].firstMatch
        // Choosing a frame adds a row above it, and the bar below takes a tap on what is under it.
        for _ in 0..<4 where !beside.isHittable || beside.frame.maxY > estimate.frame.minY {
            app.swipeUp(velocity: .slow)
        }
        beside.switches.firstMatch.exists ? beside.switches.firstMatch.tap() : beside.tap()
        expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: beside)
        waitForExpectations(timeout: 10)
        attach(app, "export-cover")
        openSizes(app)
        let small = app.buttons["480p"]
        XCTAssertTrue(small.waitForExistence(timeout: 10), "the size menu lists 480p")
        small.tap()
        expectation(for: enabled, evaluatedWith: start)
        waitForExpectations(timeout: 60)
        start.tap()
        let success = app.staticTexts["export-success"]
        XCTAssertTrue(success.waitForExistence(timeout: 400), "the export finishes")
        app.buttons["export-done"].tap()
        XCTAssertTrue(success.waitForNonExistence(timeout: 10), "Done closes the sheet")
    }

    /// A row under the see-through title bar counts as hittable, but the bar takes the tap.
    @MainActor
    private func openSizes(_ app: XCUIApplication) {
        let size = app.buttons["export-size"]
        let bar = app.navigationBars["Export"].frame.maxY
        for _ in 0..<8 where !size.isHittable || size.frame.minY < bar { app.swipeDown(velocity: .slow) }
        size.tap()
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SC_SHOT_DIR"], !dir.isEmpty else { return }
        try? shot.pngRepresentation.write(
            to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// The same through the system's Files picker, which gets a folder.
    @MainActor
    func testSeparateFilesGoToFilesAsAFolder() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "export", "-scDemo", "1", "-scFresh", "1"]
        app.launch()
        let start = app.buttons["export-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 90), "the sheet opens once the demo project exists")
        let separate = app.segmentedControls["export-separate"].buttons["Separate Files"]
        for _ in 0..<6 where !separate.isHittable { app.swipeUp(velocity: .slow) }
        separate.tap()
        XCTAssertTrue(app.staticTexts["export-separate-files"].waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 60)
        start.tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Save', 'Move', 'Copy'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 120), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        // A tap while the picker still slides in goes nowhere.
        expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: save)
        waitForExpectations(timeout: 30)
        var last = CGRect.null
        for _ in 0..<20 where save.frame != last {
            last = save.frame
            usleep(300_000)
        }
        save.tap()
        let success = app.staticTexts["export-success"]
        XCTAssertTrue(success.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(success.label.hasPrefix("Saved to "), success.label)
    }

    /// ADR-079: an export kept in Exports is copied to the pasteboard from the result, and again
    /// from the Exports screen. `-scExportTo exports` starts the sheet on Save to Exports, so no
    /// Photos prompt can appear.
    @MainActor
    func testCopyAKeptExportFromTheResultAndFromExports() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scScreen", "export", "-scDemo", "1", "-scFresh", "1", "-scNoAnimations", "1", "-scExportTo",
            "exports",
        ]
        app.launch()

        let start = app.buttons["export-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 90), "the sheet opens once the demo project exists")
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: start)
        waitForExpectations(timeout: 60)
        app.buttons["export-size"].tap()
        let small = app.buttons["480p"]
        XCTAssertTrue(small.waitForExistence(timeout: 10), "the size menu lists 480p")
        small.tap()
        expectation(for: enabled, evaluatedWith: start)
        waitForExpectations(timeout: 60)
        start.tap()

        let success = app.staticTexts["export-success"]
        XCTAssertTrue(success.waitForExistence(timeout: 400), "the export finishes")
        XCTAssertTrue(success.label.contains("in Exports"), success.label)
        let copy = app.buttons["export-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "Copy is offered next to Share")
        copy.tap()
        expectation(for: NSPredicate(format: "label == 'Copied'"), evaluatedWith: copy)
        waitForExpectations(timeout: 10)
        app.buttons["export-done"].tap()
        XCTAssertTrue(success.waitForNonExistence(timeout: 10), "Done closes the sheet")

        let open = app.buttons["library.exports"]
        XCTAssertTrue(open.waitForExistence(timeout: 30), app.debugDescription)
        open.tap()
        let actions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exports.actions.'"))
            .firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10), app.debugDescription)
        actions.tap()
        let menuCopy = app.buttons["Copy"]
        XCTAssertTrue(menuCopy.waitForExistence(timeout: 10), app.debugDescription)
        menuCopy.tap()
        let message = app.staticTexts["exports.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(message.label.contains("is copied"), message.label)

        // Leave Exports empty for the other tests (`-scFresh` keeps Exports).
        actions.tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), app.debugDescription)
        delete.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete'"))
        _ = confirm.firstMatch.waitForExistence(timeout: 5)
        try XCTUnwrap(confirm.allElementsBoundByIndex.last { $0.isHittable }, app.debugDescription).tap()
        XCTAssertTrue(app.descendants(matching: .any)["exports.empty"].waitForExistence(timeout: 10))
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
