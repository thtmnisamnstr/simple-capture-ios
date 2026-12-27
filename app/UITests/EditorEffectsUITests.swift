import XCTest

/// Crop, filters, green screen, speed curves, stickers, videos over the video, movement, caption
/// looks, voice and sound effects (desktop ADR-127 to ADR-134) on the demo project. What an edit
/// did is read from `m4-state`; Undo takes it back.
final class EditorEffectsUITests: EditorM5TestCase {
    @MainActor
    private func waitForClips(_ want: String, line: UInt = #line) {
        waitFor("clip_fx", in: .m4, line: line) { $0 == want }
    }

    @MainActor
    private func exists(_ id: String, line: UInt = #line) {
        let e = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 30), "\(id) missing", line: line)
    }

    /// Picks `choice` in the panel's menu `id`.
    @MainActor
    private func pick(_ choice: String, in id: String, line: UInt = #line) {
        tapInPanel(id, line: line)
        let b = app.buttons[choice].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 10), "\(choice) missing", line: line)
        b.tap()
    }

    /// The Undo of a panel at full height, or the editor's where the panel is beside the video.
    @MainActor
    private func undoInPanel() {
        let own = app.buttons["panel-undo"].firstMatch
        if own.exists { own.tap() } else { undo() }
    }

    @MainActor
    func testCropTurnAndMirrorAClip() {
        launchEditor()
        waitForFirstFrame()
        openTool("crop")
        exists("crop-frame")
        if app.buttons["panel-done"].exists { exists("panel-undo") }
        shot("crop-0")
        tapInPanel("crop-shape-1:1")
        waitForClips("--c--")
        shot("crop-1")
        undoInPanel()
        waitForClips("-----")
        tapInPanel("crop-turn")
        waitFor("turned", in: .m4) { $0 == "1" }
        tapInPanel("crop-mirror")
        let angle = app.sliders["crop-angle"].firstMatch
        XCTAssertTrue(angle.waitForExistence(timeout: 10))
        scrollTo(angle)
        let steps = revision()
        angle.adjust(toNormalizedSliderPosition: 0.7)
        waitFor("revision", in: .summary) { (Int($0) ?? 0) > steps }
        shot("crop-2")
        undoInPanel()
        undoInPanel()
        waitFor("turned", in: .m4) { $0 == "1" }
        undoInPanel()
        waitForClips("-----")
        tapInPanel("crop-turn")
        tapInPanel("crop-reset")
        waitForClips("-----")
    }

    @MainActor
    func testAFilterAnAdjustmentAndAllClips() {
        launchEditor(["-scSeek", "1"])
        waitForFirstFrame()
        tapTool("tool-split")
        waitFor("clips", in: .summary) { $0 == "2" }
        openTool("look")
        exists("look-filter-none")
        shot("look-0")
        tapInStrip("look-filter-mono", first: "look-filter-none")
        waitFor("look", in: .m4) { $0 == "none" || $0 == "mono" }
        waitForClips("-----,---l-")
        let light = app.sliders["look-brightness"].firstMatch
        XCTAssertTrue(light.waitForExistence(timeout: 10))
        scrollTo(light)
        light.adjust(toNormalizedSliderPosition: 0.7)
        shot("look-1")
        tapInPanel("look-all")
        waitForClips("---l-,---l-")
        undo()
        waitForClips("-----,---l-")
        tapInPanel("look-reset")
        waitForClips("-----,-----")
    }

    @MainActor
    func testGreenScreenByColourAndByPerson() {
        launchEditor()
        waitForFirstFrame()
        openTool("cutout")
        shot("cutout-0")
        pick("A Coloured Wall", in: "cutout-by")
        waitForClips("----g")
        exists("cutout-wall")
        shot("cutout-1")
        tapInPanel("cutout-behind-color")
        exists("cutout-behind-colour")
        shot("cutout-2")
        undo()
        undo()
        waitForClips("-----")
        // Finding people needs the Neural Engine, which most simulators don't have; the panel
        // says so and leaves the choice out.
        let without = app.staticTexts.containing(
            NSPredicate(format: "label BEGINSWITH %@", "People can't be found")
        ).firstMatch
        if !without.waitForExistence(timeout: 5) {
            pick("What Is Behind the Person", in: "cutout-by")
            waitForClips("----g")
            shot("cutout-3")
            pick("Nothing", in: "cutout-by")
            waitForClips("-----")
        }
    }

    @MainActor
    func testPlayBackwardsAndASpeedCurve() {
        launchEditor(["-scSelect", "clip:c0"])
        waitForFirstFrame()
        tapTool("tool-speed")
        exists("panel-clip")
        shot("clip-0")
        tapInPanel("clip-reversed")
        waitForClips("r----")
        undo()
        waitForClips("-----")
        tapInPanel("section-clip-ramp")
        let length = state(.summary)["duration_ns"]
        pick("Hero", in: "clip-ramp-curve")
        waitForClips("-s---")
        waitFor("duration_ns", in: .summary) { $0 != length }
        shot("clip-1")
        undo()
        waitForClips("-----")
        waitFor("duration_ns", in: .summary) { $0 == length }
    }

    @MainActor
    func testAStickerAndItsMoves() {
        launchEditor()
        waitForFirstFrame()
        openTool("picture")
        shot("picture-0")
        tapInPanel("picture-sticker")
        let heart = app.buttons["sticker-heart"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 60))
        shot("stickers")
        heart.tap()
        waitFor("over", in: .m4) { $0 == "sticker:0:0" }
        tapInPanel("section-picture-motion")
        tapInPanel("picture-moves")
        let grow = app.buttons["picture-move-grow"].firstMatch
        XCTAssertTrue(grow.waitForExistence(timeout: 10))
        grow.tap()
        waitFor("over", in: .m4) { ($0.split(separator: ":").dropFirst().first.flatMap { Int($0) } ?? 0) > 1 }
        shot("picture-1")
        tapInPanel("picture-still")
        waitFor("over", in: .m4) { $0 == "sticker:0:0" }
        tapInPanel("picture-key")
        waitFor("over", in: .m4) { $0 == "sticker:1:0" }
    }

    @MainActor
    func testAVideoOverTheVideoIsCroppedSpedUpAndSplit() {
        launchEditor(["-scAdd", "video"])
        waitForFirstFrame()
        waitFor("over", in: .m4, timeout: 120) { $0 == "film:0:0" }
        exists("panel-picture")
        shot("film-0")
        let long = Int(state(.m5)["picture_to"] ?? "") ?? 0
        tapInPanel("picture-speed-2-1")
        waitFor("picture_to") { (Int($0) ?? .max) < long }
        undo()
        waitFor("picture_to") { Int($0) == long }
        tapInPanel("section-picture-crop")
        let frame = app.descendants(matching: .any)["picture-crop-frame"].firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 20))
        scrollTo(frame)
        // From the middle: a swipe that starts at an edge takes the crop's handle.
        let middle = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(
            forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -80)),
            withVelocity: .default,
            thenHoldForDuration: 0.2)
        waitFor("over", in: .m4) { $0 == "film:0:0" }
        tapInPanel("picture-crop-shape-1:1")
        waitFor("over", in: .m4) { $0 == "film:0:1" }
        shot("film-1")
        undoInPanel()
        waitFor("over", in: .m4) { $0 == "film:0:0" }
        let done = app.buttons["panel-done"]
        if done.exists { done.tap() }
    }

    @MainActor
    func testVoiceAndSoundEffects() {
        launchEditor()
        waitForFirstFrame()
        openTool("audio")
        tapInPanel("audio-add-effect")
        let add = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'effect-add-'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        shot("effects")
        add.tap()
        waitFor("sounds") { $0 == "1" }
        shot("audio-1")
        tapInPanel("sound-speed-2-1")
        waitFor("sound_speeds", in: .m4) { $0 == "2/1" }
        undo()
        waitFor("sound_speeds", in: .m4) { $0 == "1/1" }
        undo()
        waitFor("sounds") { $0 == "0" }
        pick("Robot", in: "audio-voice-mic")
        waitFor("voice_mic", in: .m4) { $0 == "robot" }
        shot("audio-2")
    }

    @MainActor
    func testTheCameraIsTurnedAndColoured() {
        launchEditor(demo: "camera")
        waitForFirstFrame()
        openTool("camera")
        tapInPanel("camera-turned-90")
        waitFor("cam_turned", in: .m4) { $0 == "1" }
        shot("camera-0")
        tapInPanel("section-camera-look")
        tapInStrip("camera-look-filter-mono", first: "camera-look-filter-none")
        waitFor("cam_look", in: .m4) { $0 == "mono" }
        shot("camera-1")
        tapInPanel("section-camera-cutout")
        pick("A Coloured Wall", in: "camera-cutout-by")
        waitFor("cam_cutout", in: .m4) { $0 == "color" }
        shot("camera-2")
    }

    @MainActor
    func testTheEffectPanelsPassTheAccessibilityAudit() throws {
        launchEditor(["-scAdd", "video"])
        waitForFirstFrame()
        waitFor("over", in: .m4, timeout: 120) { $0 == "film:0:0" }
        func audit(_ panel: String) throws {
            let done = app.buttons["panel-done"]
            if done.exists, done.frame.minY > app.frame.height * 0.3 {
                Audit.raiseSheet(app, top: done.frame.minY - 16)
            }
            try Audit.run(app, "Panel \(panel)")
            if done.exists { done.tap() }
        }
        exists("panel-picture")
        try audit("picture with a video")
        for tool in ["crop", "look"] {
            openTool(tool)
            exists("effect-clips")
            try audit(tool)
        }
        openTool("cutout")
        pick("A Coloured Wall", in: "cutout-by")
        waitForClips("----g")
        try audit("cutout")
    }
}
