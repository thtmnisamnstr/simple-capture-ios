import XCTest

/// The editor on the synthetic demo project (`-scScreen editor -scDemo 1`): playback, the
/// lifecycle rule of docs/PLAN.md D.6 and one test per clip edit of M3.3, each asserting the
/// document changed and that Undo restores it. State is read from the debug `key=value` pairs
/// in the value of the `editor-summary` element. `-scFresh 1` (the app shell's launch argument)
/// removes earlier projects, so every test starts from a new six-second, one-clip demo.
final class EditorTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Helpers

    /// The element whose value carries the debug state.
    @MainActor
    var summary: XCUIElement { app.descendants(matching: .any)["editor-summary"].firstMatch }

    @MainActor
    @discardableResult
    func launchEditor() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scScreen", "editor", "-scDemo", "1", "-scFresh", "1"]
        app.launch()
        self.app = app
        XCTAssertTrue(summary.waitForExistence(timeout: 300), "editor never showed")
        waitFor("phase", timeout: 300) { $0 == "ready" }
        waitFor("clips") { $0 == "1" }
        return app
    }

    /// The editor's debug state.
    @MainActor
    func state() -> [String: String] {
        let value = summary.value as? String ?? ""
        guard let semi = value.firstIndex(of: ";") else { return [:] }
        var tail = String(value[value.index(after: semi)...]).trimmingCharacters(in: .whitespaces)
        var out: [String: String] = [:]
        if let t = tail.range(of: " title=") {
            out["title"] = String(tail[t.upperBound...])
            tail = String(tail[..<t.lowerBound])
        }
        for pair in tail.split(separator: " ") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    @MainActor
    func int(_ key: String) -> Int64 { Int64(state()[key] ?? "") ?? -1 }

    /// Waits until `key` satisfies `ok`, failing with the last state otherwise.
    @MainActor
    func waitFor(
        _ key: String, timeout: TimeInterval = 45, file: StaticString = #filePath, line: UInt = #line,
        _ ok: (String) -> Bool
    ) {
        let end = Date().addingTimeInterval(timeout)
        var last: [String: String] = [:]
        while Date() < end {
            last = state()
            if let v = last[key], ok(v) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("\(key) never matched; state \(last)", file: file, line: line)
    }

    /// Taps a button, scrolling the tool strip until it is on screen.
    @MainActor
    func tap(_ id: String) {
        let b = app.buttons[id]
        XCTAssertTrue(b.waitForExistence(timeout: 30), "\(id) missing")
        let strip = app.scrollViews["editor-tools"]
        if strip.exists {
            for _ in 0..<6 {
                let f = b.frame
                let visible = strip.frame
                if f.minX >= visible.minX - 1 && f.maxX <= visible.maxX + 1 { break }
                if f.midX > visible.midX { strip.swipeLeft() } else { strip.swipeRight() }
            }
        }
        b.tap()
    }

    /// Playback events come from the render thread, which on a cold simulator first spends a
    /// while compiling Metal shaders; wait for the first preview frame.
    @MainActor
    func waitForFirstFrame() {
        waitFor("frame", timeout: 300) { $0 == "1" }
    }

    @MainActor
    func clips() -> [XCUIElement] {
        let q = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'timeline-clip:'"))
        return q.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Moves the playhead to a fraction of the timeline with the scrubber. A synthesized slider
    /// drag can land well short of the asked position on a busy machine, so it tries again until
    /// the playhead is within a tenth of the timeline of it.
    @MainActor
    func scrub(to fraction: CGFloat) {
        let s = app.sliders["editor-scrubber"]
        XCTAssertTrue(s.waitForExistence(timeout: 30))
        let duration = Double(int("duration_ns"))
        for _ in 0..<4 {
            s.adjust(toNormalizedSliderPosition: fraction)
            let end = Date().addingTimeInterval(3)
            while Date() < end {
                let at = Double(int("playhead_ns")) / max(duration, 1)
                if abs(at - Double(fraction)) <= 0.1 { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
        }
        XCTFail("the scrubber never reached \(fraction); state \(state())")
    }

    /// Plays and waits until the playhead has moved `seconds` of timeline. On a loaded
    /// simulator playback can run slower than real time, so this waits on the playhead rather
    /// than on the wall clock; a playhead that stops (a dead audio clock, trap 18) still fails.
    @MainActor
    func playAndExpectAdvance(by seconds: Int64, timeout: TimeInterval = 60) {
        let before = int("playhead_ns")
        tap("editor-play")
        waitFor("playing") { $0 == "1" }
        waitFor("playhead_ns", timeout: timeout) { (Int64($0) ?? 0) - before >= seconds * 1_000_000_000 }
    }

    @MainActor
    func splitInHalf() {
        scrub(to: 0.5)
        waitFor("playhead_ns") { (Int64($0) ?? 0) > 2_000_000_000 }
        tap("tool-split")
        waitFor("clips") { $0 == "2" }
    }

    @MainActor
    func selectClip(_ i: Int) {
        let c = clips()
        XCTAssertGreaterThan(c.count, i, "no clip \(i)")
        c[i].tap()
        waitFor("selected") { $0 == "1" }
    }

    @MainActor
    func undo() {
        tap("editor-undo")
    }

    // MARK: Playback

    @MainActor
    func testPlaysTwoSecondsAndThePlayheadAdvances() {
        launchEditor()
        waitForFirstFrame()
        scrub(to: 0)
        playAndExpectAdvance(by: 2)
    }

    @MainActor
    func testTenBackgroundCyclesWhilePlayingLeaveItPlayable() {
        launchEditor()
        waitForFirstFrame()
        for _ in 0..<10 {
            if state()["playing"] != "1" {
                scrub(to: 0)
                tap("editor-play")
                waitFor("playing") { $0 == "1" }
            }
            XCUIDevice.shared.press(.home)
            let away = NSPredicate { obj, _ in
                let state = (obj as? XCUIApplication)?.state
                return state == .runningBackground || state == .runningBackgroundSuspended
            }
            wait(for: [XCTNSPredicateExpectation(predicate: away, object: app)], timeout: 60)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
            XCTAssertTrue(summary.waitForExistence(timeout: 60))
        }
        if state()["playing"] == "1" { tap("editor-play") }
        waitFor("playing") { $0 == "0" }
        scrub(to: 0)
        playAndExpectAdvance(by: 2)
    }

    // MARK: Clip edits

    @MainActor
    func testSplitAtThePlayheadAndUndo() {
        launchEditor()
        splitInHalf()
        XCTAssertEqual(int("duration_ns"), 6_000_000_000)
        undo()
        waitFor("clips") { $0 == "1" }
    }

    @MainActor
    func testRippleDeleteAndUndo() {
        launchEditor()
        splitInHalf()
        selectClip(1)
        tap("tool-delete")
        waitFor("clips") { $0 == "1" }
        XCTAssertLessThan(int("duration_ns"), 6_000_000_000)
        undo()
        waitFor("clips") { $0 == "2" }
        waitFor("duration_ns") { $0 == "6000000000" }
    }

    @MainActor
    func testRangeDeleteAndUndo() {
        launchEditor()
        scrub(to: 0.25)
        tap("tool-mark-in")
        scrub(to: 0.75)
        tap("tool-mark-out")
        waitFor("range") { $0 != "none" }
        tap("tool-delete")
        // The scrubber lands near, not exactly on, the asked positions; any shorter project
        // with the range used up proves the range delete.
        waitFor("duration_ns") { (Int64($0) ?? 0) < 6_000_000_000 }
        XCTAssertEqual(state()["range"], "none")
        undo()
        waitFor("duration_ns") { $0 == "6000000000" }
    }

    @MainActor
    func testDuplicateAndUndo() {
        launchEditor()
        selectClip(0)
        tap("tool-duplicate")
        waitFor("clips") { $0 == "2" }
        XCTAssertEqual(int("duration_ns"), 12_000_000_000)
        undo()
        waitFor("clips") { $0 == "1" }
        waitFor("duration_ns") { $0 == "6000000000" }
    }

    @MainActor
    func testSpeedAndUndo() {
        launchEditor()
        selectClip(0)
        tap("tool-speed")
        tap("clip-speed-2-1")
        waitFor("fast") { $0 == "1" }
        XCTAssertEqual(int("duration_ns"), 3_000_000_000)
        tap("panel-done")
        undo()
        waitFor("fast") { $0 == "0" }
        waitFor("duration_ns") { $0 == "6000000000" }
    }

    @MainActor
    func testMuteAndUndo() {
        launchEditor()
        selectClip(0)
        tap("tool-mute")
        waitFor("muted") { $0 == "1" }
        undo()
        waitFor("muted") { $0 == "0" }
    }

    @MainActor
    func testCopyPasteAndUndo() {
        launchEditor()
        selectClip(0)
        tap("tool-copy")
        waitFor("clipboard_ns") { (Int64($0) ?? 0) > 0 }
        scrub(to: 0)
        tap("tool-paste")
        waitFor("clips") { $0 == "2" }
        XCTAssertEqual(int("duration_ns"), 12_000_000_000)
        undo()
        waitFor("clips") { $0 == "1" }
    }

    @MainActor
    func testCutAndUndo() {
        launchEditor()
        splitInHalf()
        selectClip(0)
        tap("tool-cut")
        waitFor("clips") { $0 == "1" }
        XCTAssertGreaterThan(int("clipboard_ns"), 0)
        undo()
        waitFor("clips") { $0 == "2" }
    }

    @MainActor
    func testTrimByDraggingAnEdgeAndUndo() {
        launchEditor()
        selectClip(0)
        let clip = clips()[0]
        let from = clip.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5))
        let to = from.withOffset(CGVector(dx: -clip.frame.width / 3, dy: 0))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        waitFor("duration_ns") { (Int64($0) ?? 0) < 5_500_000_000 }
        XCTAssertLessThan(int("sel_out_ms"), 5_500)
        undo()
        waitFor("duration_ns") { $0 == "6000000000" }
    }

    @MainActor
    func testReorderByLongPressDragAndUndo() {
        launchEditor()
        splitInHalf()
        let before = state()["order"]
        let c = clips()
        let from = c[0].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = c[1].coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        from.press(forDuration: 1.0, thenDragTo: to)
        waitFor("order") { $0 != before }
        undo()
        waitFor("order") { $0 == before }
    }

    @MainActor
    func testRenameFromTheTitle() {
        launchEditor()
        tap("editor-title")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 30))
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.clearAndType("Renamed Demo")
        alert.buttons["Rename"].firstMatch.tap()
        waitFor("title") { $0 == "Renamed Demo" }
    }
}

extension XCUIElement {
    func clearAndType(_ text: String) {
        tap()
        if let old = value as? String, !old.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        typeText(text)
    }
}
