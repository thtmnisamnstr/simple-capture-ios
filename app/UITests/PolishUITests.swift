import XCTest

/// Markers and chapters, earlier versions, saved frames, the screen above the camera, Find Text to
/// Hide and exporting a part (desktop ADR-110 to 115), through the editor's own controls.
final class PolishUITests: EditorM5TestCase {
    @MainActor
    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    private func done() {
        let b = app.buttons["panel-done"]
        if b.exists { b.tap() }
    }

    @MainActor
    func testAMarkerIsAddedNamedAndDeletedAndUndoBringsItBack() {
        launchEditor()
        waitForFirstFrame()
        openTool("markers")
        XCTAssertTrue(element("markers-empty").waitForExistence(timeout: 10))
        tapInPanel("markers-add")
        let name = app.textFields["marker-name-0"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        waitFor("markers", in: .summary) { $0 == "1" }
        name.tap()
        name.typeText("Start here\n")
        waitFor("chapters", in: .summary) { $0 == "1" }
        XCTAssertTrue(app.buttons["markers-copy"].isEnabled)
        shoot("markers")
        tapInPanel("marker-delete-0")
        waitFor("markers", in: .summary) { $0 == "0" }
        done()
        undo()
        waitFor("markers", in: .summary) { $0 == "1" }
    }

    @MainActor
    func testAMarkersNameIsKeptWhenThePanelCloses() {
        launchEditor()
        waitForFirstFrame()
        openTool("markers")
        tapInPanel("markers-add")
        let name = app.textFields["marker-name-0"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.tap()
        name.typeText("Never sent")
        if app.buttons["panel-done"].exists { done() } else { openTool("captions") }
        waitFor("chapters", in: .summary) { $0 == "1" }
    }

    @MainActor
    func testAMarkersNameIsKeptWhenTheEditorCloses() throws {
        launchEditor()
        waitForFirstFrame()
        openTool("markers")
        tapInPanel("markers-add")
        let name = app.textFields["marker-name-0"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.tap()
        name.typeText("Never sent")
        guard !app.buttons["panel-done"].exists else {
            throw XCTSkip("the sheet covers Back while typing at compact width; run on sc-editor-ipad")
        }
        app.buttons["editor-back"].tap()
        let demo = element("library.item.Demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 30))
        demo.tap()
        waitFor("phase", in: .summary, timeout: 60) { $0 == "ready" }
        waitFor("chapters", in: .summary) { $0 == "1" }
    }

    @MainActor
    func testTheFrameUnderThePlayheadIsSaved() {
        launchEditor()
        waitForFirstFrame()
        tapTool("tool-save-frame")
        XCTAssertTrue(element("frame-picture").waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["frame-save-photos"].isHittable)
        shoot("saved-frame")
        app.buttons["frame-done"].tap()
        XCTAssertTrue(element("frame-picture").waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testTheScreenGoesAboveTheCamera() {
        launchEditor(demo: "camera")
        waitForFirstFrame()
        openTool("frame")
        XCTAssertFalse(element("frame-screen-above").exists, "a wide frame has no top and bottom")
        tapInPanel("frame-aspect-9:16")
        tapInPanel("frame-screen-above")
        waitFor("stacked", in: .summary) { $0 == "1" }
        XCTAssertTrue(element("frame-screen-height").waitForExistence(timeout: 10))
        done()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shoot("screen-above")
        openTool("camera")
        shoot("screen-above-camera")
        done()
        undo()
        waitFor("stacked", in: .summary) { $0 == "0" }
    }

    @MainActor
    func testAnEarlierVersionComesBackAndFindTextLooks() {
        launchEditor()
        waitForFirstFrame()
        openTool("versions")
        XCTAssertTrue(element("versions-empty").waitForExistence(timeout: 10))
        done()
        app.typeKey(.rightArrow, modifierFlags: .shift)
        waitFor("playhead_ns", in: .summary) { $0 == "1000000000" }
        tapTool("tool-split")
        waitFor("clips", in: .summary) { $0 == "2" }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        openTool("versions")
        let restore = app.buttons["version-restore-0"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        shoot("versions")
        restore.tap()
        waitFor("clips", in: .summary) { $0 == "1" }
        done()
        undo()
        waitFor("clips", in: .summary) { $0 == "2" }
        openTool("blur")
        tapInPanel("blur-find")
        XCTAssertTrue(element("sensitive-close").waitForExistence(timeout: 20))
        let end = Date().addingTimeInterval(120)
        while element("sensitive-progress").exists, Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertFalse(element("sensitive-error").exists)
        XCTAssertTrue(element("sensitive-none").exists || element("sensitive-hide").exists)
        shoot("find-text")
    }

    @MainActor
    func testTheMarkedPartCanBeExportedAlone() {
        launchEditor()
        waitForFirstFrame()
        app.typeKey("i", modifierFlags: [])
        waitFor("range", in: .summary) { $0.hasPrefix("0-") }
        app.typeKey(.rightArrow, modifierFlags: .shift)
        waitFor("playhead_ns", in: .summary) { $0 == "1000000000" }
        app.typeKey("o", modifierFlags: [])
        waitFor("range", in: .summary) { $0 == "0-1000000000" }
        app.buttons["editor-export"].tap()
        XCTAssertTrue(element("export-range").waitForExistence(timeout: 30))
        shoot("export-part")
    }

    /// The largest text keeps the panels' controls in reach.
    @MainActor
    func testThePanelsAtTheLargestText() {
        launchEditor(["-scTextSize", "xxxl"])
        waitForFirstFrame()
        openTool("markers")
        tapInPanel("markers-add")
        XCTAssertTrue(app.textFields["marker-name-0"].waitForExistence(timeout: 20))
        shoot("markers-xxxl")
    }

    @MainActor
    func testANewerCopyOnTheOtherDeviceIsOffered() {
        launchEditor(["-scOffer", "1"])
        XCTAssertTrue(element("handoff-offer").waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["handoff-offer-copy"].isHittable)
        shoot("offer")
        app.buttons["handoff-offer-dismiss"].tap()
        XCTAssertTrue(element("handoff-offer").waitForNonExistence(timeout: 10))
    }
}
