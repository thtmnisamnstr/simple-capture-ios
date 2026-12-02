import XCTest

/// Screenshots of the editor in landscape, which `scripts/sim.sh shot` cannot take because
/// `simctl` does not rotate a headless simulator. Runs only when the test runner gets
/// `SC_SHOT_DIR` (pass `TEST_RUNNER_SC_SHOT_DIR=<dir>` to xcodebuild); it writes
/// `<dir>/<name>.png`.
final class EditorScreenshotTests: XCTestCase {
    @MainActor
    func testLandscapeEditorScreenshot() throws {
        guard let dir = ProcessInfo.processInfo.environment["SC_SHOT_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SC_SHOT_DIR to take screenshots")
        }
        let name = ProcessInfo.processInfo.environment["SC_SHOT_NAME"] ?? "editor-landscape"
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "editor", "-scDemo", "1", "-scFresh", "1"]
        if let look = ProcessInfo.processInfo.environment["SC_SHOT_APPEARANCE"] {
            app.launchArguments += ["-scAppearance", look]
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let summary = app.descendants(matching: .any)["editor-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 300))
        // Thumbnails, then the first preview frame (the simulator compiles Metal shaders first).
        sleep(30)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        XCUIDevice.shared.orientation = .portrait
    }
}
