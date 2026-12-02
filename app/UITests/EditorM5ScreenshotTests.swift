import XCTest

/// Screenshots of the Text, Blur and Remove Silences panels with something to show (a selected
/// text, a selected box, found silences). Runs only when the test runner gets `SC_SHOT_DIR`
/// (`TEST_RUNNER_SC_SHOT_DIR=<dir>`); `SC_SHOT_NAME` prefixes the file names,
/// `SC_SHOT_APPEARANCE` (light, dark) and `SC_SHOT_TEXTSIZE` (xxxl) pass to the app.
final class EditorM5ScreenshotTests: EditorM5TestCase {
    @MainActor
    func testPanelScreenshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SC_SHOT_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SC_SHOT_DIR to take screenshots")
        }
        let name = env["SC_SHOT_NAME"] ?? "m5"
        var extra: [String] = []
        if let look = env["SC_SHOT_APPEARANCE"] { extra += ["-scAppearance", look] }
        if let size = env["SC_SHOT_TEXTSIZE"] { extra += ["-scTextSize", size] }
        launchEditor(extra)
        waitForFirstFrame()

        func shot(_ suffix: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(suffix).png"))
        }

        openTool("text")
        tapInPanel("text-add")
        waitFor("quads") { $0 == "1" }
        try shot("text")
        let sheet = app.descendants(matching: .any)["panel-text"].firstMatch
        if app.buttons["panel-done"].exists {
            sheet.swipeUp(velocity: .slow)
            try shot("text-large")
            sheet.swipeUp(velocity: .slow)
            sheet.swipeUp(velocity: .slow)
            try shot("text-large-lower")
            app.buttons["panel-done"].tap()
        }

        openTool("blur")
        tapInPanel("blur-add")
        waitFor("blur_sel") { $0 == "1" }
        try shot("blur")
        if app.buttons["panel-done"].exists { app.buttons["panel-done"].tap() }

        openTool("silences")
        tapInPanel("silences-min-500")
        waitFor("marks") { (Int($0) ?? 0) > 0 }
        try shot("silences")
    }
}
