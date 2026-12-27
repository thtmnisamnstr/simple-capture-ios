import XCTest

/// Pictures, music, transitions, fades, joining and the social apps' guide (desktop ADR-120 to
/// ADR-125) on the demo project. `-scAdd` stands in for the Photos and Files pickers.
final class EditorAdditionsUITests: EditorM5TestCase {
    @MainActor
    private func done() {
        let b = app.buttons["panel-done"]
        if b.exists { b.tap() }
    }

    /// What was just added is selected, which opens its panel.
    @MainActor
    private func panelOpened(_ tool: String) {
        let panel = app.descendants(matching: .any)["panel-\(tool)"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 30), "panel-\(tool) missing")
    }

    @MainActor
    private func durationNs() -> Int { Int(state(.summary)["duration_ns"] ?? "") ?? -1 }

    @MainActor
    func testMoveResizeAndFadeAPictureAndUndo() {
        launchEditor(["-scAdd", "picture"])
        waitForFirstFrame()
        waitFor("pictures") { $0 == "1" }
        waitFor("picture_x") { $0 == "0.500" }
        waitFor("picture_quads") { $0 == "1" }
        panelOpened("picture")

        let box = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'preview-picture-'")
        ).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 30))
        let from = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: -60, dy: 0)))
        waitFor("picture_x") { Double($0).map { $0 < 0.45 } ?? false }
        undo()
        waitFor("picture_x") { $0 == "0.500" }

        let size = app.sliders["picture-size"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 20))
        scrollTo(size)
        let before = state(.m5)["picture_size"]
        size.adjust(toNormalizedSliderPosition: 0.9)
        waitFor("picture_size") { $0 != before }

        let end = durationNs() / 1_000_000
        tapInPanel("picture-whole")
        waitFor("picture_to") { $0 == "\(end)" }
        waitFor("picture_from") { $0 == "0" }
        tapInPanel("picture-duplicate")
        waitFor("pictures") { $0 == "2" }
        tapInPanel("picture-delete")
        waitFor("pictures") { $0 == "1" }
        tapInPanel("picture-row-0")
        waitFor("picture_from") { $0 == "0" }
    }

    @MainActor
    func testMusicGetsQuieterRepeatsAndIsDeleted() {
        launchEditor(["-scAdd", "music"])
        waitFor("sounds") { $0 == "1" }
        waitFor("sound_duck") { $0 == "12" }
        panelOpened("audio")
        tapInPanel("sound-duck")
        waitFor("sound_duck") { $0 == "0" }
        undo()
        waitFor("sound_duck") { $0 == "12" }
        tapInPanel("sound-repeat")
        waitFor("sounds") { (Int($0) ?? 0) >= 3 }
        undo()
        waitFor("sounds") { $0 == "1" }
        tapInPanel("audio-delete-voice")
        waitFor("sounds") { $0 == "0" }
    }

    @MainActor
    func testADissolveAtACutAndAFade() {
        launchEditor(["-scSeek", "2"])
        waitForFirstFrame()
        openTool("transitions")
        XCTAssertFalse(app.buttons["transition-dissolve"].exists, "one clip has no cut")
        done()
        tapTool("tool-split")
        waitFor("clips", in: .summary) { $0 == "2" }
        openTool("transitions")
        let length = durationNs()
        tapInPanel("transition-dissolve")
        waitFor("transitions") { $0 == "dissolve" }
        XCTAssertEqual(durationNs(), length, "a transition takes no time")
        tapInPanel("transition-wipe")
        waitFor("transitions") { $0 == "wipe" }
        undo()
        waitFor("transitions") { $0 == "dissolve" }
        let fade = app.sliders["fade-in"].firstMatch
        XCTAssertTrue(fade.waitForExistence(timeout: 20))
        scrollTo(fade)
        fade.adjust(toNormalizedSliderPosition: 0.3)
        waitFor("fade_in") { (Int($0) ?? 0) > 0 }
        undo()
        waitFor("fade_in") { $0 == "0" }
    }

    @MainActor
    func testJoinARecordingAndOnlyACamera() {
        launchEditor(["-scSecond", "1", "-scNoAnimations", "1"])
        let length = durationNs()
        joinSheet()
        app.buttons["join-add"].tap()
        waitFor("joined") { $0 == "1" }
        waitFor("duration_ns", in: .summary) { (Int($0) ?? 0) > length * 3 / 2 }
        let joined = durationNs()
        undo()
        waitFor("duration_ns", in: .summary) { $0 == "\(length)" }

        joinSheet()
        app.buttons["join-part"].firstMatch.tap()
        let camera = app.buttons["Only the Camera"].firstMatch
        XCTAssertTrue(camera.waitForExistence(timeout: 10), app.debugDescription)
        camera.tap()
        app.buttons["join-add"].tap()
        waitFor("camera_clips") { (Int($0) ?? 0) > 0 }
        XCTAssertLessThan(durationNs(), joined, "it lies over the video")
    }

    /// Opens Join a Recording and picks "Second".
    @MainActor
    private func joinSheet() {
        tapTool("tool-join")
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'join-item-'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30))
        item.tap()
        XCTAssertTrue(app.buttons["join-part"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testTheGuideIsForATallFrameOnly() {
        launchEditor()
        waitForFirstFrame()
        openTool("frame")
        XCTAssertFalse(app.buttons["frame-guide"].exists)
        tapInPanel("frame-aspect-9:16")
        tapInPanel("frame-guide")
        let all = app.buttons["All of Them"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        waitFor("guide") { (Int($0) ?? 0) > 0 }
        tapInPanel("frame-guide")
        app.buttons["Nothing"].firstMatch.tap()
        waitFor("guide") { $0 == "0" }
    }

    @MainActor
    func testTheNewPanelsPassTheAccessibilityAudit() throws {
        launchEditor(["-scAdd", "picture,music", "-scSeek", "2"])
        waitForFirstFrame()
        waitFor("pictures") { $0 == "1" }
        waitFor("sounds") { $0 == "1" }
        func audit(_ panel: String) throws {
            let done = app.buttons["panel-done"]
            if done.exists, done.frame.minY > app.frame.height * 0.3 {
                Audit.raiseSheet(app, top: done.frame.minY - 16)
            }
            try Audit.run(app, "Panel \(panel) with an item")
        }
        panelOpened("audio")
        try audit("audio")
        done()
        openTool("picture")
        tapInPanel("picture-row-0")
        waitFor("picture_from") { _ in true }
        try audit("picture")
        done()
        tapTool("tool-split")
        waitFor("clips", in: .summary) { $0 == "2" }
        openTool("transitions")
        tapInPanel("transition-slide")
        waitFor("transitions") { $0 == "slide" }
        try audit("transitions")
        done()
        tapTool("tool-join")
        XCTAssertTrue(app.staticTexts["join-none"].waitForExistence(timeout: 30))
        app.buttons["join-cancel"].tap()
    }

    static let joinFooter =
        "Its screen, camera and sound go in with your edits, and this video gets longer. The other recording stays as it is."

    @MainActor
    func testTheJoinFooterGrowsWithTheText() {
        func height(_ args: [String]) -> CGFloat {
            launchEditor(["-scSecond", "1", "-scTool", "join"] + args)
            let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'join-item-'"))
                .firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 30))
            item.tap()
            let footer = app.staticTexts[Self.joinFooter]
            for _ in 0..<8 where !(footer.exists && footer.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(footer.isHittable)
            return footer.frame.height
        }
        let (plain, largest) = (height([]), height(["-scTextSize", "xxxl"]))
        XCTAssertGreaterThan(largest, plain * 1.4, "\(plain) to \(largest)")
    }

    @MainActor
    func testJoinPassesTheAccessibilityAudit() throws {
        launchEditor(["-scSecond", "1"])
        joinSheet()
        try Audit.run(app, "Join a Recording")
    }
}
