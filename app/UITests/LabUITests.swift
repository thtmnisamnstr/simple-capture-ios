import XCTest

/// The debug Lab (docs/PLAN.md D.3, M0.8): every item is listed, and the Render item's frame
/// counter keeps advancing across ten background/foreground cycles.
final class LabUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    static let items = ["text", "render", "audio-clock", "export", "decode", "two-cameras"]

    @MainActor
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement, swipes: Int = 10) -> XCUIElement {
        var n = 0
        while !(e.exists && e.isHittable) && n < swipes {
            app.swipeUp()
            n += 1
        }
        return e
    }

    @MainActor
    func testLabListsEveryItem() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "lab"]
        app.launch()
        XCTAssertTrue(app.buttons["lab-run-all"].waitForExistence(timeout: 15))
        for id in Self.items {
            let run = reveal(app, app.buttons["lab-run-\(id)"])
            XCTAssertTrue(run.exists, "Run button for \(id)")
            XCTAssertTrue(run.isEnabled)
        }
    }

    @MainActor
    private func frames(_ app: XCUIApplication) -> Int {
        let label = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Frames: '")
        ).firstMatch
        guard label.exists else { return -1 }
        return Int(label.label.dropFirst("Frames: ".count).prefix { $0.isNumber }) ?? -1
    }

    @MainActor
    func testRenderSurvivesTenBackgroundCycles() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "lab", "-scLab", "render"]
        app.launch()
        let result = app.descendants(matching: .any).matching(identifier: "lab-result-render").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "the Render item finished")
        XCTAssertTrue(["PASS", "FAIL"].contains(result.label), result.label)
        let before = frames(app)
        XCTAssertGreaterThan(before, 0, "the pattern presented frames")
        for _ in 0..<10 {
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        }
        let deadline = Date().addingTimeInterval(10)
        while frames(app) <= before && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertGreaterThan(frames(app), before, "the frame counter advanced after the cycles")
        XCTAssertTrue(app.buttons["lab-run-all"].exists, "still on the Lab screen")
    }

    @MainActor
    func testTextItemPassesFromTheLaunchArgument() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "lab", "-scLab", "text"]
        app.launch()
        let result = app.descendants(matching: .any).matching(identifier: "lab-result-text").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        XCTAssertEqual(result.label, "PASS")
    }
}
