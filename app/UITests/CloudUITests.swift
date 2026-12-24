import XCTest

/// ADR-098, with an empty folder in iCloud's place (`-scCloud`).
final class CloudUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scFresh", "1", "-scNoAnimations", "1"] + args
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testAnotherDevicesCopyIsAddedToTheLibrary() throws {
        let app = launch(["-scDemo", "1", "-scCloud", "other", "-scScreen", "cloud"])
        let copy = app.buttons["cloud-copy-here"]
        XCTAssertTrue(copy.waitForExistence(timeout: 120))
        XCTAssertGreaterThanOrEqual((copy.frame.height * 100).rounded() / 100, 44, "\(copy.frame)")
        shoot(app, "cloud-waiting")
        copy.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["cloud-outcome"].firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["\u{201C}Demo\u{201D} is in the Library."].exists)
        XCTAssertTrue(app.descendants(matching: .any)["cloud-empty"].firstMatch.exists)
        app.buttons["cloud-done"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["library.item.Demo"].firstMatch.waitForExistence(timeout: 30))
    }

    @MainActor
    func testCopyFromTheLibraryAsksToTurnItOnThenCopies() throws {
        let app = launch(["-scDemo", "1", "-scCloud", "off"])
        let item = app.descendants(matching: .any)["library.item.Demo"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 120))
        item.press(forDuration: 2)
        let menu = app.buttons["Copy to iCloud"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        let on = app.buttons["cloud-turn-on"]
        XCTAssertTrue(on.waitForExistence(timeout: 30))
        shoot(app, "cloud-off")
        on.tap()
        let row = app.descendants(matching: .any)["cloud-item-Demo"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        shoot(app, "cloud-copied")
        app.buttons["cloud-remove"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["cloud-empty"].firstMatch.waitForExistence(timeout: 30))
    }

    @MainActor
    func testABuildWithoutICloudDoesNotMentionIt() throws {
        let app = launch([])
        let more = app.buttons["library.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 60))
        more.tap()
        XCTAssertTrue(app.buttons["Oldest First"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["library.cloud"].exists)
    }
}
