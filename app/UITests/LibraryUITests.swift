import XCTest

/// docs/PLAN.md M1.4: the demo appears, is renamed and deleted (with confirmation), and the empty
/// state shows. Each test starts from an empty Library (`-scFresh 1`).
final class LibraryUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scFresh", "1"] + args
        app.launch()
        return app
    }

    @MainActor
    private func item(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any)["library.item.\(title)"]
    }

    @MainActor
    private func openMenu(_ element: XCUIElement) {
        element.press(forDuration: 1.2)
    }

    @MainActor
    func testEmptyStateExplainsRecordAndImport() throws {
        let app = launch([])
        let empty = app.descendants(matching: .any)["library.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["No recordings yet"].exists)
        let record = app.buttons["library.record"]
        let importButton = app.buttons["library.import"]
        XCTAssertTrue(record.isHittable && importButton.isHittable)
        for b in [record, importButton, app.buttons["library.settings"]] {
            XCTAssertGreaterThanOrEqual(b.frame.width, 44, b.identifier)
            XCTAssertGreaterThanOrEqual(b.frame.height, 44, b.identifier)
        }
    }

    @MainActor
    func testDemoAppearsThenRenameAndDelete() throws {
        let app = launch(["-scDemo", "1"])
        let demo = item(app, "Demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 300), "the demo project did not appear")
        XCTAssertTrue(demo.label.hasPrefix("Demo, "), demo.label)

        // Rename through the long-press menu and the alert.
        openMenu(demo)
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 15), app.debugDescription)
        rename.tap()
        let alert = app.alerts["Rename Recording"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Morning walk")
        alert.buttons["Rename"].tap()
        let renamed = item(app, "Morning walk")
        XCTAssertTrue(renamed.waitForExistence(timeout: 20), "the renamed project did not appear")
        XCTAssertFalse(demo.exists)

        // Delete asks first; Cancel keeps the project.
        openMenu(renamed)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Delete “Morning walk”?"].waitForExistence(timeout: 5))
        confirmButton(app, "Cancel").tap()
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))

        openMenu(renamed)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Delete “Morning walk”?"].waitForExistence(timeout: 5))
        confirmButton(app, "Delete").tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.empty"].waitForExistence(timeout: 20))
        XCTAssertFalse(renamed.exists)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// The confirmation dialog is an action sheet on iPhone and a popover on iPad.
    @MainActor
    private func confirmButton(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let inSheet = app.sheets.buttons[label]
        if inSheet.waitForExistence(timeout: 2) { return inSheet }
        return app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.last
            ?? app.buttons[label]
    }

    @MainActor
    func testToolbarAndBottomBarOpenTheirScreens() throws {
        let app = launch([])
        let record = app.buttons["library.record"]
        XCTAssertTrue(app.buttons["library.settings"].waitForExistence(timeout: 30))
        app.buttons["library.settings"].tap()
        XCTAssertTrue(waitUntil { !record.isHittable }, "Settings did not cover the Library")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(waitUntil { record.isHittable }, "Settings did not close")

        app.buttons["library.import"].tap()
        XCTAssertTrue(waitUntil { !record.isHittable }, "Import did not open")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(waitUntil { record.isHittable }, "Import did not close")
    }

    @MainActor
    func testLibraryPassesTheAccessibilityAudit() throws {
        let app = launch(["-scDemo", "1"])
        XCTAssertTrue(item(app, "Demo").waitForExistence(timeout: 300))
        try app.performAccessibilityAudit()
    }
}
