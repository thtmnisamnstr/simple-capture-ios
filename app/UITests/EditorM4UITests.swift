import XCTest

/// docs/PLAN.md M4: the camera bubble, the Frame panel and the Sound panel on the demo project
/// (`-scDemo camera` adds a camera track; `-scFresh 1` starts from an empty Library). Each control
/// changes the document and Undo puts it back. State is read from the debug `key=value` pairs of
/// the `m4-state` element (CameraFrameSoundDebug) and of `editor-summary`.
final class EditorM4UITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Helpers

    @MainActor
    func launch(camera: Bool = true, extra: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments =
            ["-scScreen", "editor", "-scDemo", camera ? "camera" : "1", "-scFresh", "1"] + extra
        app.launch()
        self.app = app
        XCTAssertTrue(element("m4-state").waitForExistence(timeout: 300), "editor never showed")
        waitFor("phase", in: "editor-summary", timeout: 300) { $0 == "ready" }
    }

    @MainActor
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    func state(_ id: String = "m4-state") -> [String: String] {
        var value = element(id).value as? String ?? ""
        if let semi = value.firstIndex(of: ";") { value = String(value[value.index(after: semi)...]) }
        if let t = value.range(of: " title=") { value = String(value[..<t.lowerBound]) }
        var out: [String: String] = [:]
        for pair in value.split(separator: " ") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    @MainActor
    func waitFor(
        _ key: String, in id: String = "m4-state", timeout: TimeInterval = 45, file: StaticString = #filePath,
        line: UInt = #line, _ ok: (String) -> Bool
    ) {
        let end = Date().addingTimeInterval(timeout)
        var last: [String: String] = [:]
        while Date() < end {
            last = state(id)
            if let v = last[key], ok(v) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("\(key) never matched; state \(last)", file: file, line: line)
    }

    @MainActor
    func value(_ key: String) -> String { state()[key] ?? "" }

    /// Waits for the first preview frame (the simulator compiles Metal shaders first).
    @MainActor
    func waitForFrame() {
        waitFor("frame", in: "editor-summary", timeout: 300) { $0 == "1" }
    }

    /// Taps a button, scrolling the tool strip until it is on screen (as EditorTests does).
    @MainActor
    func tapTool(_ id: String) {
        let b = app.buttons[id]
        XCTAssertTrue(b.waitForExistence(timeout: 30), "\(id) missing")
        let strip = app.scrollViews["editor-tools"]
        if strip.exists {
            for _ in 0..<8 {
                let f = b.frame
                let visible = strip.frame
                if f.minX >= visible.minX - 1 && f.maxX <= visible.maxX + 1 { break }
                let dx = max(min(visible.midX - f.midX, visible.width * 0.4), -visible.width * 0.4)
                let from = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(
                    forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.2)
            }
        }
        b.tap()
    }

    /// Opens a tool panel (a sheet on iPhone, the inspector on iPad). A sheet is dragged up to
    /// its medium detent: more controls on screen, and Undo above it still reachable.
    @MainActor
    func openPanel(_ tool: String, large: Bool = true) {
        tapTool("tool-\(tool)")
        let panel = element("panel-\(tool)")
        XCTAssertTrue(panel.waitForExistence(timeout: 30))
        if large && element("panel-done").exists {
            let grab = panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(
                CGVector(dx: 0, dy: -8))
            grab.press(
                forDuration: 0.1,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// Scrolls the open panel until `el` can be tapped: slow drags from the panel's left margin
    /// (never a fling, which could pull the sheet down, and never on a slider).
    @MainActor
    func reveal(_ el: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el.waitForExistence(timeout: 30), "\(el) missing", file: file, line: line)
        let scroll = app.scrollViews.containing(.any, identifier: el.identifier).firstMatch
        // Until it is wholly inside the scroll view, not just its centre (a slider's thumb can
        // sit at an end that is cut off).
        for _ in 0..<15 where scroll.exists {
            let s = scroll.frame
            let f = el.frame
            var dy: CGFloat = 0
            if f.maxY > s.maxY - 8 { dy = -min(f.maxY - s.midY, s.height * 0.6) }
            if f.minY < s.minY + 8 { dy = min(s.midY - f.minY, s.height * 0.6) }
            if dy == 0 && el.isHittable { break }
            if dy == 0 { dy = -s.height * 0.3 }
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: .slow,
                thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(el.isHittable, "\(el.identifier) not hittable", file: file, line: line)
    }

    @MainActor
    func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let el = element(id)
        reveal(el, file: file, line: line)
        el.tap()
    }

    /// Flips a SwiftUI toggle by tapping its switch.
    @MainActor
    func flip(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let el = app.switches[id].firstMatch
        reveal(el, file: file, line: line)
        let inner = el.switches.firstMatch
        if inner.exists {
            inner.tap()
        } else {
            el.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    @MainActor
    func slide(_ id: String, to position: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let el = app.sliders[id].firstMatch
        reveal(el, file: file, line: line)
        // A synthesized slider drag that starts on a thumb at the very end of its track is
        // sometimes dropped on a loaded simulator; try again until the slider's value moves.
        let before = el.value as? String
        for _ in 0..<3 {
            el.adjust(toNormalizedSliderPosition: position)
            if (el.value as? String) != before { return }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            if (el.value as? String) != before { return }
        }
    }

    /// Waits until `element` stops moving (the preview lays out and re-renders after opening).
    @MainActor
    func waitUntilSettled(_ element: XCUIElement, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        var last = element.frame
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            let now = element.frame
            if now == last { return }
            last = now
        }
        XCTFail("\(element) never stopped moving")
    }

    @MainActor
    func undo() { element("editor-undo").tap() }

    /// Does `change`, waits until `key` differs, then Undo and waits until it is back.
    @MainActor
    func changeAndUndo(
        _ key: String, file: StaticString = #filePath, line: UInt = #line, _ change: () -> Void
    ) {
        let before = value(key)
        XCTAssertFalse(before.isEmpty, "no \(key) in \(state())", file: file, line: line)
        change()
        waitFor(key, file: file, line: line) { $0 != before }
        undo()
        waitFor(key, file: file, line: line) { $0 == before }
    }

    // MARK: Camera panel

    @MainActor
    func testCameraPanelEveryControlAndUndo() {
        launch()
        waitFor("cam") { $0 == "1" }
        openPanel("camera")
        changeAndUndo("cam_visible") { flip("camera-visible") }
        changeAndUndo("cam_shape") { tap("camera-shape-rect_16_9") }
        // Rounded shows the Corners slider; a drag on it is one undo step.
        tap("camera-shape-rounded")
        waitFor("cam_shape") { $0 == "rounded" }
        changeAndUndo("cam_radius") { slide("camera-corners", to: 0.9) }
        undo()
        waitFor("cam_shape") { $0 == "circle" }
        changeAndUndo("cam_size") { tap("camera-size-l") }
        changeAndUndo("cam_size") { slide("camera-size", to: 0.7) }
        changeAndUndo("cam_cx") { tap("camera-corner-top_left") }
        changeAndUndo("cam_zoom") { slide("camera-zoom", to: 0.8) }
        slide("camera-zoom", to: 0.8)
        waitFor("cam_zoom") { $0 != "1.000" }
        changeAndUndo("cam_zoom") { tap("camera-zoom-reset") }
        undo()
        waitFor("cam_zoom") { $0 == "1.000" }
        changeAndUndo("cam_mirror") { flip("camera-mirror") }
        changeAndUndo("cam_border") { flip("camera-border") }
        changeAndUndo("cam_shadow") { slide("camera-shadow", to: 0.6) }
    }

    @MainActor
    func testCameraKeyframesAndUndo() {
        launch()
        waitForFrame()
        openPanel("camera")
        // The playhead is at the start, on the one keyframe: Add is off, Delete too.
        XCTAssertFalse(element("camera-key-add").isEnabled)
        XCTAssertFalse(element("camera-key-delete").isEnabled)
        if element("panel-done").exists { tap("panel-done") }
        scrubToMiddle()
        openPanel("camera")
        changeAndUndo("cam_keys") { tap("camera-key-add") }
        tap("camera-key-add")
        waitFor("cam_keys") { $0 == "2" }
        waitFor("cam_key_here") { $0 == "1" }
        changeAndUndo("cam_keys") { tap("camera-key-delete") }
        changeAndUndo("cam_keys") { tap("camera-key-everywhere") }
        undo()
        waitFor("cam_keys") { $0 == "1" }
    }

    @MainActor
    func scrubToMiddle() {
        let clip = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'timeline-clip:'")
        ).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 30))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        clip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor("playhead_ns", in: "editor-summary") { (Int64($0) ?? 0) > 1_000_000_000 }
    }

    /// Unlink, select the camera clip on its lane, slide it, undo, link again. The camera lane is
    /// only reachable beside the inspector: on a phone the Camera sheet covers the timeline, so
    /// this runs on the iPad simulator (the link switch itself is also checked on the phone).
    @MainActor
    func testUnlinkSlideAndUndo() throws {
        launch()
        waitForFrame()
        openPanel("camera")
        changeAndUndo("linked") { flip("camera-linked") }
        guard element("panel-done").exists == false else {
            throw XCTSkip("the Camera sheet covers the timeline at compact width; run on sc-editor-ipad")
        }
        flip("camera-linked")
        waitFor("linked") { $0 == "0" }
        let camClip = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'timeline-cameraClip:'")
        ).firstMatch
        XCTAssertTrue(camClip.waitForExistence(timeout: 30))
        camClip.tap()
        waitFor("selected", in: "editor-summary") { $0 == "1" }
        changeAndUndo("cam_edl") { tap("camera-slide-later-1s") }
        changeAndUndo("cam_edl") { tap("camera-slide-later-frame") }
        undo()
        waitFor("linked") { $0 == "1" }
    }

    // MARK: The bubble on the preview

    @MainActor
    func testBubbleDragPinchCornerAndTapUndo() {
        launch()
        waitForFrame()
        let bubble = element("camera-bubble")
        XCTAssertTrue(bubble.waitForExistence(timeout: 60), "no camera bubble on the preview")
        waitUntilSettled(bubble)
        // Drag the body: the centre moves; one Undo puts it back (the drag is one step).
        changeAndUndo("cam_cx") {
            let from = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(
                forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: -80, dy: -30)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3)
        }
        // Drag the top-left handle (just outside the corner of a small bubble) outwards: bigger.
        waitUntilSettled(bubble)
        changeAndUndo("cam_size") {
            let handle = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.12))
            handle.press(
                forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: -40, dy: -40)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3)
        }
        waitUntilSettled(bubble)
        // Pinch: the size changes; one Undo.
        changeAndUndo("cam_size") { bubble.pinch(withScale: 1.6, velocity: 1) }
        // A gesture selects the bubble; a tap toggles the selection.
        XCTAssertEqual(value("cam_selected"), "1")
        bubble.tap()
        waitFor("cam_selected") { $0 == "0" }
        bubble.tap()
        waitFor("cam_selected") { $0 == "1" }
    }

    // MARK: Frame panel

    @MainActor
    func testFramePanelEveryControlAndUndo() {
        launch(camera: false)
        waitForFrame()
        openPanel("frame")
        for a in ["16:9", "4:3", "1:1", "4:5", "9:16"] {
            changeAndUndo("aspect") { tap("frame-aspect-\(a)") }
        }
        changeAndUndo("fit") { tap("frame-fit-cover") }
        changeAndUndo("bg") { tap("frame-solid-blue") }
        changeAndUndo("bg") { tap("frame-gradient-ocean") }
        changeAndUndo("framing") { tap("frame-section-cover") }
        changeAndUndo("framing") { tap("frame-section-contain") }
        tap("frame-section-cover")
        waitFor("framing") { $0 == "cover" }
        changeAndUndo("focus_x") { slide("frame-focus-x", to: 0.1) }
        changeAndUndo("focus_y") { slide("frame-focus-y", to: 0.9) }
        changeAndUndo("framing") { tap("frame-section-default") }
        XCTAssertTrue(element("frame-image").exists)
    }

    /// After a flick the slider glides on, and iOS reports each value on the way as a drag.
    @MainActor
    func testAFlickOnASliderIsOneUndoStep() {
        launch(camera: false)
        waitForFrame()
        openPanel("frame")
        tap("frame-section-cover")
        waitFor("framing") { $0 == "cover" }
        let slider = app.sliders["frame-focus-x"].firstMatch
        reveal(slider)
        changeAndUndo("focus_x") {
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.02,
                thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)),
                withVelocity: XCUIGestureVelocity(rawValue: 1500), thenHoldForDuration: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
    }

    // MARK: Sound panel

    @MainActor
    func testSoundPanelVolumeMuteResetAndUndo() {
        launch(camera: false)
        openPanel("audio")
        changeAndUndo("muted_mic") { flip("audio-on-mic") }
        changeAndUndo("gain_mic") { slide("audio-gain-mic", to: 0.2) }
        slide("audio-gain-mic", to: 0.2)
        waitFor("gain_mic") { $0 != "0" }
        changeAndUndo("gain_mic") { tap("audio-reset-mic") }
        undo()
        waitFor("gain_mic") { $0 == "0" }
    }

    // MARK: Screenshots

    /// Each panel, written to `SC_SHOT_DIR` (pass `TEST_RUNNER_SC_SHOT_DIR`) as
    /// `<SC_SHOT_NAME or m4>-<panel>.png`, with `SC_SHOT_APPEARANCE` and `SC_SHOT_TEXT=xxxl`.
    @MainActor
    func testPanelScreenshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SC_SHOT_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SC_SHOT_DIR to take screenshots")
        }
        var extra: [String] = []
        if let look = env["SC_SHOT_APPEARANCE"] { extra += ["-scAppearance", look] }
        if env["SC_SHOT_TEXT"] == "xxxl" { extra += ["-scTextSize", "xxxl"] }
        launch(extra: extra)
        waitForFrame()
        let name = env["SC_SHOT_NAME"] ?? "m4"
        func shot(_ suffix: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(suffix).png"))
        }
        let bubble = element("camera-bubble")
        if bubble.waitForExistence(timeout: 30) { bubble.tap() }
        try shot("bubble")
        for tool in ["camera", "frame", "audio"] {
            openPanel(tool, large: false)
            try shot(tool)
            if element("panel-done").exists {
                // Drag the sheet's grabber to the large detent.
                let sheet = element("panel-\(tool)")
                let grab = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(
                    CGVector(dx: 0, dy: -8))
                grab.press(
                    forDuration: 0.1,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
                try shot("\(tool)-large")
                tap("panel-done")
            }
        }
    }

    /// ADR-094 at the largest text size: the bar for a kept take leaves the editor's own bars on
    /// screen, and the take recorder keeps Record in reach.
    @MainActor
    func testCameraTakesFitAtTheLargestText() throws {
        launch(camera: true, extra: ["-scKept", "1", "-scTextSize", "xxxl"])
        let add = app.buttons["kept-take-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        XCTAssertTrue(add.isHittable)
        XCTAssertGreaterThanOrEqual((add.frame.height * 100).rounded() / 100, 44)
        XCTAssertTrue(app.buttons["editor-export"].isHittable)
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(element("editor-tools").frame), "\(element("editor-tools").frame)")
        attach("kept-take")
        app.buttons["kept-take-delete"].tap()
        let delete = app.buttons["Delete Recording"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        delete.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 10))

        openPanel("camera", large: false)
        let ask = element("camera-record-take")
        reveal(ask)
        ask.tap()
        let record = app.buttons["take-record"]
        XCTAssertTrue(record.waitForExistence(timeout: 20))
        XCTAssertTrue(record.isHittable)
        XCTAssertTrue(app.buttons["take-cancel"].isHittable)
        attach("take-sheet")
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Desktop ADR-080 / iOS ADR-065: a camera take recorded in the editor (the synthetic camera
    /// in the simulator) lands on the camera lane as "Take 2"; a second one as "Take 3".
    @MainActor
    func testRecordingCameraTakesInTheEditor() throws {
        launch(camera: true)
        waitForFrame()
        for n in [2, 3] {
            openPanel("camera", large: false)
            let ask = element("camera-record-take")
            reveal(ask)
            ask.tap()
            let record = app.buttons["take-record"]
            XCTAssertTrue(record.waitForExistence(timeout: 20), "the take recorder opens")
            record.tap()
            XCTAssertTrue(
                element("take-recording").waitForExistence(timeout: 30), "recording after the countdown")
            sleep(2)
            app.buttons["take-stop"].tap()
            // Saved when the recorder is ready again; then close it to see the timeline.
            XCTAssertTrue(record.waitForExistence(timeout: 60))
            let enabled = NSPredicate(format: "isEnabled == true")
            XCTAssertEqual(
                XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: record)], timeout: 60),
                .completed)
            app.buttons["take-cancel"].tap()
            waitFor("takes", timeout: 30) { $0.contains("camera-\(n)") }
        }
    }

    /// Desktop ADR-105 to ADR-107: hold a frame, record a voice-over (the synthetic microphone in the
    /// simulator) and even out the sound.
    @MainActor
    func testHoldAFrameAndRecordAVoiceOver() throws {
        launch(camera: true)
        waitForFrame()
        tapTool("tool-hold")
        waitFor("held", in: "editor-summary", timeout: 30) { $0 == "1" }

        openPanel("audio", large: false)
        let ask = element("audio-record-voice")
        reveal(ask)
        ask.tap()
        let record = app.buttons["take-record"]
        XCTAssertTrue(record.waitForExistence(timeout: 20), "the voice recorder opens")
        XCTAssertFalse(element("take-camera").exists, "a voice-over has no camera")
        record.tap()
        XCTAssertTrue(element("take-recording").waitForExistence(timeout: 30), "recording")
        sleep(2)
        app.buttons["take-stop"].tap()
        XCTAssertTrue(record.waitForExistence(timeout: 60))
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: record)], timeout: 60),
            .completed)
        app.buttons["take-cancel"].tap()
        waitFor("voices", in: "editor-summary", timeout: 30) { $0 == "1" }

        // The new voice-over is selected, which opens Sound.
        XCTAssertTrue(element("panel-audio").waitForExistence(timeout: 30))
        attach("voice-over-selected")
        let even = element("audio-even-loudness")
        reveal(even)
        attach("voice-over-and-sound")
        even.switches.firstMatch.exists ? even.switches.firstMatch.tap() : even.tap()
        waitFor("fix", in: "editor-summary", timeout: 60) { $0 == "10" }
    }
}
