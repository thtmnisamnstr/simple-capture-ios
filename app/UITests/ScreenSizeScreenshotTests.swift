import XCTest

/// docs/PLAN.md M8.3: screenshots of several screens in one launch per screen, in landscape when
/// asked (`simctl` cannot rotate a headless simulator). Runs only with `SC_SHOT_DIR` (pass
/// `TEST_RUNNER_SC_SHOT_DIR=<dir>`). `SC_SHOT_SET` lists the shots as
/// `name:launch args;name:launch args`; `SC_SHOT_LANDSCAPE=1` rotates first; `SC_SHOT_SETTLE`
/// is the seconds to wait after launch (default 20).
final class ScreenSizeScreenshotTests: XCTestCase {
    @MainActor
    func testScreenshotSet() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SC_SHOT_DIR"], let set = env["SC_SHOT_SET"] else {
            throw XCTSkip("set TEST_RUNNER_SC_SHOT_DIR and TEST_RUNNER_SC_SHOT_SET to take screenshots")
        }
        let settle = Double(env["SC_SHOT_SETTLE"] ?? "") ?? 20
        XCUIDevice.shared.orientation = env["SC_SHOT_LANDSCAPE"] == "1" ? .landscapeLeft : .portrait
        for entry in set.split(separator: ";") {
            let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
            guard let name = parts.first else { continue }
            let app = XCUIApplication()
            app.launchArguments = parts.count > 1 ? parts[1].split(separator: " ").map(String.init) : []
            app.launch()
            RunLoop.current.run(until: Date().addingTimeInterval(settle))
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
