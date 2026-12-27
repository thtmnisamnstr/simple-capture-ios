import XCTest

/// Text, blur boxes and Remove Silences on the synthetic demo project (docs/PLAN.md M5): each
/// test makes the edit through the panels or the preview, checks the document changed, and that
/// Undo restores it. Document state comes from two debug elements: `editor-summary` (clips,
/// duration, undo) and `m5-state` (text, blur boxes and timeline marks), both `key=value` pairs.
class EditorM5TestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Helpers

    @MainActor
    func launchEditor(_ extra: [String] = [], demo: String = "1") {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "editor", "-scDemo", demo, "-scFresh", "1"] + extra
        app.launch()
        self.app = app
        XCTAssertTrue(
            app.descendants(matching: .any)["editor-summary"].firstMatch.waitForExistence(timeout: 300),
            "editor never showed")
        waitFor("phase", in: .summary, timeout: 300) { $0 == "ready" }
    }

    enum Source: String {
        case summary = "editor-summary"
        case m5 = "m5-state"
        case m4 = "m4-state"
    }

    /// Writes `<name>.png` when the runner gets `SC_SHOT_DIR`, as EditorScreenshotTests does.
    @MainActor
    func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SC_SHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    @MainActor
    func state(_ source: Source) -> [String: String] {
        var value = app.descendants(matching: .any)[source.rawValue].firstMatch.value as? String ?? ""
        if source == .summary {
            guard let semi = value.firstIndex(of: ";") else { return [:] }
            value = String(value[value.index(after: semi)...])
            if let t = value.range(of: " title=") { value = String(value[..<t.lowerBound]) }
        }
        var out: [String: String] = [:]
        for pair in value.split(separator: " ") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    @MainActor
    func waitFor(
        _ key: String, in source: Source = .m5, timeout: TimeInterval = 45, file: StaticString = #filePath,
        line: UInt = #line, _ ok: (String) -> Bool
    ) {
        let end = Date().addingTimeInterval(timeout)
        var last: [String: String] = [:]
        while Date() < end {
            last = state(source)
            if last["undecodable", default: "0"] != "0" { break }
            if let v = last[key], ok(v) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("\(key) never matched; \(source.rawValue) \(last)", file: file, line: line)
    }

    /// Taps a tool-strip button, dragging the strip slowly until the button is on screen.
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

    /// Opens a tool: a sheet at compact width (raised to full height so every control can be
    /// reached), the inspector at regular width.
    @MainActor
    func openTool(_ tool: String) {
        tapTool("tool-\(tool)")
        let panel = app.descendants(matching: .any)["panel-\(tool)"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 20), "panel-\(tool) missing")
    }

    /// Taps a control in the open panel, scrolling the panel up until it can be hit.
    @MainActor
    func tapInPanel(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 20), "\(id) missing", file: file, line: line)
        scrollTo(e)
        e.tap()
    }

    /// Taps a tile of the filter strip, scrolling the strip sideways until it can be hit.
    @MainActor
    func tapInStrip(_ id: String, first: String, file: StaticString = #filePath, line: UInt = #line) {
        let start = app.descendants(matching: .any)[first].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20), "\(first) missing", file: file, line: line)
        scrollTo(start)
        let row = start.frame.midY
        let e = app.descendants(matching: .any)[id].firstMatch
        let screen = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<12 where !e.exists || e.frame.midX > app.frame.width - 24 {
            screen.withOffset(CGVector(dx: app.frame.width * 0.8, dy: row)).press(
                forDuration: 0.05,
                thenDragTo: screen.withOffset(CGVector(dx: app.frame.width * 0.3, dy: row)),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        e.tap()
    }

    /// Drags the panel by the edge of its margin, which the crop picture's handles don't reach, until the
    /// middle of `e` is well inside it.
    @MainActor
    func scrollTo(_ e: XCUIElement) {
        let scroll = app.scrollViews.containing(.any, identifier: e.identifier).firstMatch
        var (last, share) = (0.0, 1.0)
        for _ in 0..<15 {
            guard scroll.exists, e.exists else { return }
            let box = scroll.frame
            let away = box.midY - e.frame.midY
            if abs(away) < box.height / 2 - 36 { return }
            // It glides on past the drag's end, so a drag back after going too far is a shorter one.
            if away * last < 0 { share /= 2 }
            last = away
            let by = min(max(away * share, -box.height * 0.7), box.height * 0.7)
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: by < 0 ? 0.88 : 0.12))
                .withOffset(CGVector(dx: 3, dy: 0))
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: by)),
                withVelocity: .default,
                thenHoldForDuration: 0.2)
        }
    }

    @MainActor
    func undo() {
        let b = app.buttons["editor-undo"]
        XCTAssertTrue(b.waitForExistence(timeout: 10))
        b.tap()
    }

    @MainActor
    func revision() -> Int { Int(state(.summary)["revision"] ?? "") ?? -1 }

    /// Waits for the first preview frame (the simulator compiles Metal shaders first).
    @MainActor
    func waitForFirstFrame() {
        waitFor("frame", in: .summary, timeout: 300) { $0 == "1" }
    }

}

final class EditorM5Tests: EditorM5TestCase {
    // MARK: Text

    @MainActor
    func testAddTextRestyleItAndUndo() {
        launchEditor()
        openTool("text")
        tapInPanel("text-add")
        waitFor("texts") { $0 == "1" }
        waitFor("text_sel") { $0 == "1" }
        waitFor("text_font") { $0 == "Inter" }
        waitFor("text_fill") { $0 == "#ffffff" }

        // A preset: one edit.
        tapInPanel("text-preset-Outline")
        waitFor("text_font") { $0 == "Montserrat" }
        waitFor("text_weight") { $0 == "900" }

        // A colour swatch: one more.
        tapInPanel("text-fill-ffd60a")
        waitFor("text_fill") { $0 == "#ffd60a" }

        // A size drag is one undo step however many values it sent.
        let size = app.sliders["text-size"]
        XCTAssertTrue(size.waitForExistence(timeout: 10))
        scrollTo(size)
        size.adjust(toNormalizedSliderPosition: 0.8)
        waitFor("text_size") { $0 != "72" }

        undo()
        waitFor("text_size") { $0 == "72" }
        waitFor("text_fill") { $0 == "#ffd60a" }
        undo()
        waitFor("text_fill") { $0 == "#ffffff" }
        waitFor("text_font") { $0 == "Montserrat" }
        undo()
        waitFor("text_font") { $0 == "Inter" }
        undo()
        waitFor("texts") { $0 == "0" }
    }

    @MainActor
    func testTypeTextInThePanelAndOrderLayers() {
        launchEditor()
        openTool("text")
        tapInPanel("text-add")
        waitFor("texts") { $0 == "1" }
        let field =
            app.textViews["text-content"].exists
            ? app.textViews["text-content"] : app.textFields["text-content"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // Tap at the right end of the first line so the caret lands after "Your text".
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.3)).tap()
        field.typeText(" now")
        waitFor("text_content") { $0 == "Your_text_now" }
        // Typing is one undo step.
        let rev = revision()
        tapInPanel("text-duplicate")
        waitFor("texts") { $0 == "2" }
        XCTAssertGreaterThan(revision(), rev)
        tapInPanel("text-back")
        waitFor("text_layer") { $0 == "-1" }
        undo()
        waitFor("text_layer") { $0 == "0" }
    }

    @MainActor
    func testDragTextOnThePreviewAndUndo() {
        launchEditor()
        waitForFirstFrame()
        openTool("text")
        tapInPanel("text-add")
        waitFor("texts") { $0 == "1" }
        waitFor("quads") { $0 == "1" }
        waitFor("text_x") { $0 == "0.500" }
        let box = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'preview-text-'")
        ).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 30))
        let from = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: -60, dy: 0)))
        waitFor("text_x") { Double($0).map { $0 < 0.45 } ?? false }
        undo()
        waitFor("text_x") { $0 == "0.500" }
    }

    // MARK: Blur

    @MainActor
    func testBlackBoxAndUndo() {
        launchEditor()
        openTool("blur")
        tapInPanel("blur-add")
        waitFor("blurs") { $0 == "1" }
        waitFor("blur_sel") { $0 == "1" }
        waitFor("blur_style") { $0 == "pixelate" }
        tapInPanel("blur-style-black")
        waitFor("black") { $0 == "1" }
        undo()
        waitFor("black") { $0 == "0" }
        waitFor("blurs") { $0 == "1" }
        undo()
        waitFor("blurs") { $0 == "0" }
    }

    @MainActor
    func testDrawABoxOnThePreviewAndUndo() {
        launchEditor()
        waitForFirstFrame()
        openTool("blur")
        tapInPanel("blur-draw")
        waitFor("drawing") { $0 == "1" }
        let area = app.descendants(matching: .any)["blur-draw-area"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 20))
        let from = area.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2))
        from.press(
            forDuration: 0.1, thenDragTo: area.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)))
        waitFor("blurs") { $0 == "1" }
        waitFor("drawing") { $0 == "0" }
        waitFor("blur_x") { Double($0).map { abs($0 - 0.1) < 0.05 } ?? false }
        waitFor("blur_w") { Double($0).map { abs($0 - 0.3) < 0.05 } ?? false }
        undo()
        waitFor("blurs") { $0 == "0" }
    }

    // MARK: Zoom and Draw

    @MainActor
    func testZoomInPanAndUndo() {
        launchEditor()
        waitForFirstFrame()
        openTool("zoom")
        XCTAssertFalse(app.buttons["zoom-clicks"].exists, "a recording made here has no clicks")
        tapInPanel("zoom-add")
        waitFor("zooms") { $0 == "1" }
        waitFor("zoom_scale") { $0 == "1.8×" }
        let picture = app.descendants(matching: .any)["preview-zoom"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 20))
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)).press(
            forDuration: 0.1,
            thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)))
        waitFor("zoom_x") { Double($0).map { $0 > 0.55 } ?? false }
        undo()
        waitFor("zoom_x") { $0 == "0.500" }
        undo()
        waitFor("zooms") { $0 == "0" }
    }

    @MainActor
    func testTheSizeSliderAndAPinchAreTwoSteps() {
        launchEditor()
        waitForFirstFrame()
        openTool("zoom")
        tapInPanel("zoom-add")
        waitFor("zoom_scale") { $0 == "1.8×" }
        let size = app.sliders["zoom-size"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 20))
        size.adjust(toNormalizedSliderPosition: 0.6)
        waitFor("zoom_scale") { $0 != "1.8×" }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let slid = state(.m5)["zoom_scale"]
        let picture = app.descendants(matching: .any)["preview-zoom"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 20))
        picture.pinch(withScale: 0.6, velocity: -1)
        waitFor("zoom_scale") { $0 != slid }
        undo()
        waitFor("zoom_scale") { $0 == slid }
        undo()
        waitFor("zoom_scale") { $0 == "1.8×" }
    }

    @MainActor
    func testDrawAnArrowRecolorMoveAndUndo() {
        launchEditor()
        waitForFirstFrame()
        openTool("draw")
        tapInPanel("draw-arrow")
        waitFor("shape") { $0 == "arrow" }
        let area = app.descendants(matching: .any)["draw-area"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 20))
        area.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).press(
            forDuration: 0.1, thenDragTo: area.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        waitFor("drawings") { $0 == "1" }
        waitFor("shape") { $0 == "none" }
        waitFor("draw_kind") { $0 == "arrow" }
        waitFor("draw_x") { Double($0).map { abs($0 - 0.2) < 0.05 } ?? false }
        waitFor("draw_to_x") { Double($0).map { abs($0 - 0.6) < 0.05 } ?? false }
        tapInPanel("draw-color-0a84ff")
        waitFor("draw_color") { $0 == "#0a84ff" }
        undo()
        waitFor("draw_color") { $0 == "#ff3b30" }
        undo()
        waitFor("drawings") { $0 == "0" }
    }

    // MARK: Silences

    @MainActor
    func testFindSilencesAndRemoveThemInOneStep() {
        launchEditor()
        let before = Int64(state(.summary)["duration_ns"] ?? "") ?? -1
        openTool("silences")
        // The demo clicks once a second, so its silences are under a second long.
        tapInPanel("silences-min-500")
        waitFor("marks") { (Int($0) ?? 0) > 0 }
        let summary = app.descendants(matching: .any)["silences-summary"].firstMatch
        XCTAssertTrue(summary.label.contains("Marked on the timeline"), summary.label)
        tapInPanel("silences-remove")
        waitFor("duration_ns", in: .summary) { (Int64($0) ?? 0) < before }
        waitFor("clips", in: .summary) { (Int($0) ?? 0) > 1 }
        undo()
        waitFor("duration_ns", in: .summary) { Int64($0) == before }
        waitFor("clips", in: .summary) { $0 == "1" }
    }

    // MARK: Accessibility

    /// The text, blur and silences panels (and the preview boxes) pass the audit. Issues on the
    /// rest of the editor (tool strip, transport, timeline) belong to other parts of the app and
    /// are printed, not failed, here.
    @MainActor
    func testPanelsPassTheAccessibilityAudit() throws {
        launchEditor()
        waitForFirstFrame()
        let mine = ["text-", "blur-", "silences-", "preview-text-", "preview-blur-", "m5-state"]
        func audit() throws {
            // The editor's bars cap their text size and show the Large Content Viewer instead
            // (see `Audit.largeContentBars`); on an iPad the tool strip is on screen beside the
            // inspector.
            let bars = Audit.largeContentBarFrames(app)
            try app.performAccessibilityAudit(for: [.dynamicType, .hitRegion, .sufficientElementDescription])
            {
                issue in
                let id = issue.element?.identifier ?? ""
                if issue.auditType == .dynamicType, let e = issue.element,
                    bars.contains(where: { $0.contains(e.frame) })
                {
                    return true
                }
                let ours = mine.contains { id.hasPrefix($0) }
                print(
                    "audit issue (\(ours ? "ours" : "elsewhere")): \(issue.compactDescription) | \(id) | \(issue.element?.label ?? "")"
                )
                return !ours && !id.isEmpty
            }
        }
        openTool("text")
        tapInPanel("text-add")
        waitFor("quads") { $0 == "1" }
        try audit()
        if app.buttons["panel-done"].exists { app.buttons["panel-done"].tap() }
        openTool("blur")
        tapInPanel("blur-add")
        waitFor("blur_sel") { $0 == "1" }
        try audit()
        if app.buttons["panel-done"].exists { app.buttons["panel-done"].tap() }
        openTool("silences")
        tapInPanel("silences-min-500")
        waitFor("marks") { (Int($0) ?? 0) > 0 }
        try audit()
    }
}
