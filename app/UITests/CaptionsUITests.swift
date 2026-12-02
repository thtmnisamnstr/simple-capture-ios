import XCTest

/// docs/PLAN.md M10.4: the Captions panel on the demo project with the fake recognizer
/// (`SC_CAPTIONS_FAKE` holds the transcript, so no microphone, speech model or network). The
/// panel's counts are read from the value of `captions-summary`.
final class CaptionsUITests: XCTestCase {
    var app: XCUIApplication!

    static let transcript = """
        {"v":1,"locale":"en-US","words":[\
        {"start_ns":300000000,"end_ns":700000000,"text":"Hello"},\
        {"start_ns":750000000,"end_ns":1200000000,"text":"there."},\
        {"start_ns":2500000000,"end_ns":2900000000,"text":"Second"},\
        {"start_ns":2950000000,"end_ns":3400000000,"text":"caption."}]}
        """

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func launch(modelMissing: Bool = false, extra: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "editor", "-scDemo", "1", "-scFresh", "1"] + extra
        app.launchEnvironment["SC_CAPTIONS_FAKE"] = Self.transcript
        if modelMissing { app.launchEnvironment["SC_CAPTIONS_FAKE_MODEL"] = "missing" }
        app.launch()
        self.app = app
        let summary = app.descendants(matching: .any)["editor-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 300), "editor never showed")
        let ready = NSPredicate(format: "value CONTAINS 'phase=ready'")
        expectation(for: ready, evaluatedWith: summary)
        waitForExpectations(timeout: 300)
    }

    /// Taps a button, dragging the tool strip until the button is on screen.
    @MainActor
    func tap(_ id: String) {
        let b = app.buttons[id]
        XCTAssertTrue(b.waitForExistence(timeout: 30), "\(id) missing")
        let strip = app.scrollViews["editor-tools"]
        if strip.exists {
            for _ in 0..<8 {
                let f = b.frame
                let visible = strip.frame
                if f.minX >= visible.minX - 1 && f.maxX <= visible.maxX + 1 { break }
                let dx = max(min(visible.midX - f.midX, visible.width * 0.4), -visible.width * 0.4)
                let from = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(
                    forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
            }
        }
        b.tap()
    }

    @MainActor
    func waitForSummary(_ fragment: String, timeout: TimeInterval = 60) {
        let summary = app.descendants(matching: .any)["captions-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 30), "captions-summary missing")
        expectation(for: NSPredicate(format: "value CONTAINS %@", fragment), evaluatedWith: summary)
        waitForExpectations(timeout: timeout)
    }

    @MainActor
    func waitEnabled(_ id: String, timeout: TimeInterval = 30) -> XCUIElement {
        let b = app.buttons[id]
        XCTAssertTrue(b.waitForExistence(timeout: timeout), "\(id) missing")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: b)
        waitForExpectations(timeout: timeout)
        return b
    }

    /// With `TEST_RUNNER_SC_SHOT_DIR=<folder>` in xcodebuild's environment, saves a screenshot
    /// there for the Part H checklist.
    @MainActor
    func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        add(XCTAttachment(data: png, uniformTypeIdentifier: "public.png"))
        guard let dir = ProcessInfo.processInfo.environment["SC_SHOT_DIR"], !dir.isEmpty else { return }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    @MainActor
    func testGenerateUndoAndRemoveOnTheDemo() {
        launch(extra: ["-scAppearance", "light"])
        tap("tool-captions")
        waitForSummary("count=0")
        waitEnabled("captions-generate").tap()
        waitForSummary("count=2")
        shot("captions-generated-light")
        XCTAssertTrue(app.buttons["captions-remove"].waitForExistence(timeout: 10))

        if app.buttons["panel-done"].exists {
            app.buttons["panel-done"].tap()
            tap("editor-undo")
            tap("tool-captions")
        } else {
            tap("editor-undo")
        }
        waitForSummary("count=0")

        if app.buttons["panel-done"].exists {
            app.buttons["panel-done"].tap()
            tap("editor-redo")
            tap("tool-captions")
        } else {
            tap("editor-redo")
        }
        waitForSummary("count=2")
        waitEnabled("captions-remove").tap()
        waitForSummary("count=0")
    }

    @MainActor
    func testTheModelIsDownloadedOnlyFromTheButton() {
        launch(modelMissing: true)
        tap("tool-captions")
        waitForSummary("count=0")
        let download = waitEnabled("captions-download")
        XCTAssertFalse(app.buttons["captions-generate"].isEnabled, "no model, no Generate")
        download.tap()
        waitEnabled("captions-generate").tap()
        waitForSummary("count=2")
    }

    @MainActor
    func testThePanelAtTheLargestTextInDark() {
        launch(extra: ["-scAppearance", "dark", "-scTextSize", "xxxl"])
        tap("tool-captions")
        waitForSummary("count=0")
        shot("captions-panel-dark-xxxl")
        let generate = waitEnabled("captions-generate")
        XCTAssertGreaterThanOrEqual(generate.frame.height, 44)
        generate.tap()
        waitForSummary("count=2")
        XCTAssertTrue(app.buttons["captions-remove"].waitForExistence(timeout: 10))
        shot("captions-generated-dark-xxxl")
    }
}
