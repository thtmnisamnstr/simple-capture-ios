import XCTest

/// ADR-058 on the simulator: the Record screen opens on the screen recorder, offers Screen,
/// Camera and Screen + Camera, the entire screen or a selection (edited in its own sheet), and
/// the camera for Screen + Camera. The broadcast itself needs a device (★ gate).
final class ScreenRecordUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            ["-scScreen", "record", "-scSyntheticCamera", "1", "-scRecordSource", "screen"] + extra
        app.launch()
        return app
    }

    @MainActor
    func testScreenSourcesAreaAndCamera() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["record.area.screen"].waitForExistence(timeout: 30))
        for id in ["record.source.screen", "record.source.camera", "record.source.screen_camera"] {
            XCTAssertTrue(app.buttons[id].exists, "\(id) is offered")
        }
        XCTAssertTrue(app.buttons["record.source.screen"].isSelected)
        XCTAssertEqual(app.buttons["record.toggle"].label, "Record the screen")
        XCTAssertTrue(app.buttons["record.area.screen"].exists)
        XCTAssertFalse(app.buttons["record.screen-camera.front"].exists, "no camera choice for Screen")

        app.buttons["record.area.selection"].tap()
        let done = app.buttons["selection.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "choosing Selection opens the editor")
        let box = app.descendants(matching: .any)["selection.box"]
        XCTAssertTrue(box.exists)
        box.swipeUp()
        done.tap()
        XCTAssertTrue(app.buttons["record.selection.edit"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["record.area.selection"].isSelected)

        app.buttons["record.source.screen_camera"].tap()
        XCTAssertTrue(app.buttons["record.screen-camera.front"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["record.screen-camera.back"].exists)
        app.buttons["record.screen-camera.back"].tap()
        XCTAssertTrue(app.buttons["record.screen-camera.back"].isSelected)

        app.buttons["record.source.camera"].tap()
        XCTAssertTrue(app.buttons["record.mode.both"].waitForExistence(timeout: 30), "the camera recorder")
        app.buttons["record.source.screen"].tap()
        XCTAssertTrue(app.buttons["record.area.screen"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["record.area.selection"].isSelected, "the choice is remembered")
    }

    @MainActor
    func testScreenRecordAudit() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["record.toggle"].waitForExistence(timeout: 30))
        try Audit.run(app, "Record screen")
    }
}
