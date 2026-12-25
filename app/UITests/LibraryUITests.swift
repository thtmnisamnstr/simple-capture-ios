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
        app.launchArguments = ["-scFresh", "1", "-scNoAnimations", "1"] + args
        app.launch()
        return app
    }

    @MainActor
    private func item(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any)["library.item.\(title)"]
    }

    @MainActor
    private func openMenu(_ element: XCUIElement) {
        element.press(forDuration: 2.0)
    }

    /// A context-menu item. The query can match more than one element while the menu animates
    /// in; the hittable one is the menu's.
    @MainActor
    private func menuButton(_ app: XCUIApplication, _ label: String) throws -> XCUIElement {
        let query = app.buttons.matching(identifier: label)
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        _ = waitUntil { query.allElementsBoundByIndex.contains { $0.isHittable } }
        return try XCTUnwrap(query.allElementsBoundByIndex.first { $0.isHittable }, app.debugDescription)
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
        for b in [record, importButton] {
            XCTAssertGreaterThanOrEqual(b.frame.width, 44, "\(b.identifier) \(b.frame)")
            XCTAssertGreaterThanOrEqual(b.frame.height, 44, "\(b.identifier) \(b.frame)")
        }
    }

    /// Settings is its own 44 pt glass circle outside the shared toolbar glass (ADR-075), so its
    /// accessibility frame is the whole target on iOS 26 and 27 alike: at least 44 x 44 pt, and a
    /// tap 4 pt inside each edge opens Settings.
    @MainActor
    func testSettingsToolbarTargetIs44Points() throws {
        let app = launch([])
        let record = app.buttons["library.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 30))
        let settings = app.buttons["library.settings"]
        // Compared to 1/100 pt: layout can report 43.99999999999999 for a 44 pt frame.
        XCTAssertGreaterThanOrEqual((settings.frame.width * 100).rounded() / 100, 44, "\(settings.frame)")
        XCTAssertGreaterThanOrEqual((settings.frame.height * 100).rounded() / 100, 44, "\(settings.frame)")
        // A tap 4 pt inside each edge of the 44 pt target opens Settings.
        let w = settings.frame.width
        let h = settings.frame.height
        for (dx, dy) in [(w / 2, 4.0), (w / 2, h - 4), (4, h / 2), (w - 4, h / 2)] {
            let point = settings.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dx, dy: dy))
            point.tap()
            let done = app.buttons["settings-done"]
            XCTAssertTrue(
                done.waitForExistence(timeout: 10),
                "a tap at (\(dx), \(dy)) in \(settings.frame) missed Settings")
            done.tap()
            XCTAssertTrue(waitUntil { record.isHittable }, "Settings did not close")
        }
    }

    @MainActor
    func testDemoAppearsThenRenameAndDelete() throws {
        let app = launch(["-scDemo", "1"])
        let demo = item(app, "Demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 120), "the demo project did not appear")
        XCTAssertTrue(demo.label.hasPrefix("Demo, "), demo.label)
        // Let the Library settle (the demo notice goes away and the list reloads) before the
        // long press, so the press is not split by a reload.
        let making = app.descendants(matching: .any)["library.demo.making"]
        XCTAssertTrue(waitUntil(timeout: 60) { !making.exists }, "the demo notice stayed")
        // The poster is rendered by the engine and decoded off the main actor; wait for it too.
        XCTAssertTrue(
            demo.descendants(matching: .image)["library.poster"].waitForExistence(timeout: 60),
            "the demo's poster did not load: \(app.debugDescription)")

        // Rename through the long-press menu and the alert.
        openMenu(demo)
        try menuButton(app, "Rename").tap()
        let alert = app.alerts["Rename Project"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Morning walk")
        try XCTUnwrap(
            alert.buttons.matching(identifier: "Rename").allElementsBoundByIndex.first { $0.isHittable }
        ).tap()
        let renamed = item(app, "Morning walk")
        XCTAssertTrue(renamed.waitForExistence(timeout: 20), "the renamed project did not appear")
        XCTAssertFalse(demo.exists)

        // Delete asks first; Cancel keeps the project.
        openMenu(renamed)
        try menuButton(app, "Delete").tap()
        XCTAssertTrue(app.staticTexts["Delete “Morning walk”?"].waitForExistence(timeout: 5))
        cancelDialog(app, title: "Delete “Morning walk”?")
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))

        openMenu(renamed)
        try menuButton(app, "Delete").tap()
        XCTAssertTrue(app.staticTexts["Delete “Morning walk”?"].waitForExistence(timeout: 5))
        try confirmButton(app, "Delete").tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.empty"].waitForExistence(timeout: 20))
        XCTAssertFalse(renamed.exists)

        // ADR-067: it waits in Recently Deleted and comes back with Restore.
        let bin = app.buttons["library.recently-deleted"]
        XCTAssertTrue(bin.waitForExistence(timeout: 10), "the Recently Deleted row")
        bin.tap()
        let deleted = app.descendants(matching: .any)["deleted.item.Morning walk"]
        XCTAssertTrue(deleted.waitForExistence(timeout: 10), app.debugDescription)
        deleted.swipeLeft()
        let restore = app.buttons["Restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(waitUntil { !deleted.exists }, "restored")
        app.buttons["deleted.done"].tap()
        XCTAssertTrue(renamed.waitForExistence(timeout: 20), "the restored project is back")
        XCTAssertFalse(app.buttons["library.recently-deleted"].exists, "nothing left in Recently Deleted")
    }

    /// Desktop ADR-115.
    @MainActor
    func testDuplicateMakesAnotherProject() throws {
        let app = launch(["-scDemo", "1"])
        let demo = item(app, "Demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 120))
        let making = app.descendants(matching: .any)["library.demo.making"]
        XCTAssertTrue(waitUntil(timeout: 60) { !making.exists })
        XCTAssertTrue(
            demo.descendants(matching: .image)["library.poster"].waitForExistence(timeout: 60))
        openMenu(demo)
        try menuButton(app, "Duplicate").tap()
        XCTAssertTrue(item(app, "Demo copy").waitForExistence(timeout: 30))
        XCTAssertTrue(demo.exists)
    }

    /// ADR-082: Select mode picks projects by tapping, Select All toggles, and Delete in the
    /// bottom bar asks first and moves them to Recently Deleted.
    @MainActor
    func testSelectModeDeletesAfterAsking() throws {
        let app = launch(["-scDemo", "1"])
        let demo = item(app, "Demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 120), "the demo project did not appear")
        let making = app.descendants(matching: .any)["library.demo.making"]
        XCTAssertTrue(waitUntil(timeout: 60) { !making.exists }, "the demo notice stayed")

        // Select is in the ⋯ menu with Sort, as in Files.
        app.buttons["library.more"].tap()
        let select = app.buttons["library.select"]
        XCTAssertTrue(select.waitForExistence(timeout: 10), app.debugDescription)
        select.tap()
        XCTAssertTrue(app.buttons["library.select.done"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library.record"].exists, "the selection bar replaces Record and Import")
        let delete = app.buttons["library.selection.delete"]
        XCTAssertTrue(delete.exists)
        XCTAssertFalse(delete.isEnabled, "nothing is picked yet")

        demo.tap()
        XCTAssertTrue(waitUntil { demo.isSelected }, "a tap picks the project: \(app.debugDescription)")
        XCTAssertTrue(delete.isEnabled)
        XCTAssertTrue(app.buttons["library.selection.share"].isEnabled)
        try Audit.run(app, "Library (Select)")
        let all = app.buttons["library.select-all"]
        XCTAssertEqual(all.label, "Deselect All")
        all.tap()
        XCTAssertTrue(waitUntil { !demo.isSelected }, "Deselect All")
        all.tap()
        XCTAssertTrue(waitUntil { demo.isSelected }, "Select All")

        delete.tap()
        XCTAssertTrue(app.staticTexts["Delete “Demo”?"].waitForExistence(timeout: 5), app.debugDescription)
        cancelDialog(app, title: "Delete “Demo”?")
        XCTAssertTrue(demo.exists && demo.isSelected, "Cancel keeps the project and the selection")
        delete.tap()
        XCTAssertTrue(app.staticTexts["Delete “Demo”?"].waitForExistence(timeout: 5))
        try confirmButton(app, "Delete").tap()
        XCTAssertTrue(app.descendants(matching: .any)["library.empty"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["library.record"].waitForExistence(timeout: 5), "Select mode ended")
        let bin = app.buttons["library.recently-deleted"]
        XCTAssertTrue(bin.waitForExistence(timeout: 10))

        try Audit.run(app, "Library (Recently Deleted row)")

        // It is in Recently Deleted; empty it.
        bin.tap()
        XCTAssertTrue(app.descendants(matching: .any)["deleted.item.Demo"].waitForExistence(timeout: 10))
        app.buttons["deleted.all"].tap()
        try confirmButton(app, "Delete All").tap()
        XCTAssertTrue(waitUntil { !app.descendants(matching: .any)["deleted.item.Demo"].exists })
        app.buttons["deleted.done"].tap()
        XCTAssertTrue(waitUntil { !bin.exists }, "Recently Deleted is empty")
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

    /// The confirmation dialog's button (an action sheet on older layouts, a popover from the
    /// card on iOS 26). Its query can match a hidden copy too; the hittable one is the dialog's.
    @MainActor
    private func confirmButton(_ app: XCUIApplication, _ label: String) throws -> XCUIElement {
        let query = app.buttons.matching(NSPredicate(format: "label == %@", label))
        _ = waitUntil(timeout: 5) { query.allElementsBoundByIndex.contains { $0.isHittable } }
        return try XCTUnwrap(query.allElementsBoundByIndex.last { $0.isHittable }, app.debugDescription)
    }

    /// Cancels the confirmation dialog. On iOS 26 the dialog grows out of the card and has no
    /// Cancel button (a tap outside the popover cancels); older layouts show one.
    @MainActor
    private func cancelDialog(_ app: XCUIApplication, title: String) {
        let cancel = app.buttons.matching(NSPredicate(format: "label == %@", "Cancel"))
            .allElementsBoundByIndex.first { $0.isHittable }
        let outside = app.otherElements["PopoverDismissRegion"]
        if let cancel {
            cancel.tap()
        } else if outside.exists {
            outside.tap()
        } else {
            XCTFail("no way to cancel the dialog: \(app.debugDescription)")
        }
        XCTAssertTrue(
            waitUntil { !app.staticTexts[title].exists },
            "the delete dialog did not close: \(app.debugDescription)")
    }

    @MainActor
    func testToolbarAndBottomBarOpenTheirScreens() throws {
        let app = launch([])
        let record = app.buttons["library.record"]
        XCTAssertTrue(app.buttons["library.settings"].waitForExistence(timeout: 30))
        app.buttons["library.settings"].tap()
        XCTAssertTrue(waitUntil { !record.isHittable }, "Settings did not cover the Library")
        let done = app.buttons["settings-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(waitUntil { record.isHittable }, "Settings did not close")

        app.buttons["library.import"].tap()
        XCTAssertTrue(waitUntil { !record.isHittable }, "Import did not open")
        // Drag the sheet down from inside it (medium detent: the lower half of the screen).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0)))
        XCTAssertTrue(waitUntil { record.isHittable }, "Import did not close")
    }

    @MainActor
    func testLibraryPassesTheAccessibilityAudit() throws {
        let app = launch(["-scDemo", "1"])
        XCTAssertTrue(item(app, "Demo").waitForExistence(timeout: 120))
        try app.performAccessibilityAudit { issue in
            print(
                "audit issue: \(issue.compactDescription) | \(issue.detailedDescription) | \(String(describing: issue.element))"
            )
            return false
        }
    }
}
