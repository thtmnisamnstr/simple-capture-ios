import XCTest

/// Settings (docs/PLAN.md M8.5): opens with Recording, Storage and About; Licenses and the
/// privacy policy open from About.
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Scrolls the settings form up until `id` is on screen.
    @MainActor
    private func reveal(_ app: XCUIApplication, _ id: String, swipes: Int = 8) -> XCUIElement {
        let e = element(app, id)
        var n = 0
        while !(e.exists && e.isHittable) && n < swipes {
            app.swipeUp()
            n += 1
        }
        return e
    }

    @MainActor
    func testSettingsShowsStorageAndAbout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "settings"]
        app.launch()
        XCTAssertTrue(element(app, "settings-cameras").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "settings-microphone").exists)
        XCTAssertTrue(reveal(app, "settings-storage").waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(app, "settings-storage-total").waitForExistence(timeout: 10))
        XCTAssertTrue(reveal(app, "settings-storage-free").exists)
        XCTAssertTrue(reveal(app, "settings-about").exists)
        XCTAssertTrue(reveal(app, "settings-version").exists)

        let licenses = reveal(app, "settings-licenses-link")
        XCTAssertTrue(licenses.exists)
        licenses.tap()
        XCTAssertTrue(
            app.staticTexts["uniffi"].waitForExistence(timeout: 10) || app.staticTexts["Inter"].exists)
        app.navigationBars.buttons.firstMatch.tap()

        let privacy = reveal(app, "settings-privacy-link")
        XCTAssertTrue(privacy.waitForExistence(timeout: 5))
        privacy.tap()
        XCTAssertTrue(app.staticTexts["In short"].waitForExistence(timeout: 5))
    }
}
