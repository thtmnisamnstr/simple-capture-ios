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
        // "Frames: 2,432": drop the grouping separators before reading the number.
        let digits = label.label.dropFirst("Frames: ".count).prefix {
            $0.isNumber || $0 == "," || $0 == "." || $0 == "\u{202F}" || $0 == " "
        }
        return Int(digits.filter(\.isNumber)) ?? -1
    }

    @MainActor
    func testRenderSurvivesTenBackgroundCycles() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "lab", "-scLab", "render"]
        app.launch()
        let result = app.descendants(matching: .any).matching(identifier: "lab-result-render").firstMatch
        // The test pattern pushes the list down and SwiftUI builds rows lazily, so scroll to the
        // result while waiting for it, then back to the frame counter at the top.
        let deadline60 = Date().addingTimeInterval(60)
        // The short sheet of an iPad can scroll past the row before the result is in, so go back too.
        var swipes = 0
        while !result.waitForExistence(timeout: 2) && Date() < deadline60 {
            if swipes % 12 < 6 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
            swipes += 1
        }
        XCTAssertTrue(result.exists, "the Render item finished")
        XCTAssertTrue(["PASS", "FAIL"].contains(result.label), result.label)
        for _ in 0..<6
        where !app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Frames: '")).firstMatch.exists
        {
            app.swipeDown()
        }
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
        for _ in 0..<6 where !app.buttons["lab-run-all"].exists { app.swipeDown() }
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
