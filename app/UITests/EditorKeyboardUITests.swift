import XCTest

/// docs/PLAN.md M8.2: the editor's hardware-keyboard shortcuts, typed through the simulator's
/// keyboard, change the editor as the desktop keys do. Uses the `EditorTests` helpers (state in
/// the `editor-summary` value). XCUITest delivers letters, Space and keys with a modifier, but
/// not unmodified arrows, Delete, Esc, Home or End (none of them reach the app, whichever way the
/// app listens), so those are covered by the unit tests of the key table and the manual script.
extension EditorTests {
    @MainActor
    func key(_ k: String, _ mods: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(k, modifierFlags: mods)
    }

    /// Types a key that is safe to repeat until `stateKey` satisfies `ok`. The simulator's
    /// keyboard sometimes drops the first ⌘ key the runner types; retrying an idempotent key
    /// (⌘C) keeps the tests about the app, not about that.
    @MainActor
    func keyUntil(
        _ k: String, _ mods: XCUIElement.KeyModifierFlags, _ stateKey: String,
        file: StaticString = #filePath, line: UInt = #line, _ ok: (String) -> Bool
    ) {
        for _ in 0..<3 {
            key(k, mods)
            let end = Date().addingTimeInterval(8)
            while Date() < end {
                if let v = state()[stateKey], ok(v) { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
        }
        XCTFail("\(stateKey) never matched after \(k)", file: file, line: line)
    }

    @MainActor
    func testKeysPlayPauseAndStepThePlayhead() {
        launchEditor()
        waitForFirstFrame()
        key(" ")
        waitFor("playing") { $0 == "1" }
        key(" ")
        waitFor("playing") { $0 == "0" }
        scrub(to: 0)
        key(XCUIKeyboardKey.rightArrow.rawValue, .shift)
        waitFor("playhead_ns") { $0 == "1000000000" }
        key(XCUIKeyboardKey.rightArrow.rawValue, .shift)
        waitFor("playhead_ns") { $0 == "2000000000" }
        key(XCUIKeyboardKey.leftArrow.rawValue, .shift)
        waitFor("playhead_ns") { $0 == "1000000000" }
    }

    @MainActor
    func testShuttleKeys() {
        launchEditor()
        waitForFirstFrame()
        key("l")
        waitFor("playing") { $0 == "1" }
        key("k")
        waitFor("playing") { $0 == "0" }
        XCTAssertEqual(state()["shuttle"], "0")
        for _ in 0..<5 { key(XCUIKeyboardKey.rightArrow.rawValue, .shift) }
        waitFor("playhead_ns") { (Int64($0) ?? 0) >= 5_000_000_000 }
        let before = int("playhead_ns")
        key("j")
        waitFor("shuttle") { $0 == "-1" }
        waitFor("playhead_ns") { (Int64($0) ?? 0) < before - 300_000_000 }
        key("j")
        waitFor("shuttle") { $0 == "-2" }
        key("k")
        waitFor("shuttle") { $0 == "0" }
    }

    @MainActor
    func testSplitCutUndoAndRedoKeys() {
        launchEditor()
        scrub(to: 0.5)
        key("s")
        waitFor("clips") { $0 == "2" }
        selectClip(1)
        key("x", .command)
        waitFor("clips") { $0 == "1" }
        key("z", .command)
        waitFor("clips") { $0 == "2" }
        key("z", [.command, .shift])
        waitFor("clips") { $0 == "1" }
    }

    @MainActor
    func testCopyPasteDuplicateRangeAndZoomKeys() {
        launchEditor()
        waitForFirstFrame()
        selectClip(0)
        keyUntil("c", .command, "clipboard_ns") { (Int64($0) ?? 0) > 0 }
        scrub(to: 0)
        key("v", .command)
        waitFor("clips") { $0 == "2" }
        key("a", .command)
        waitFor("selected") { $0 == "2" }
        key("d", .command)
        waitFor("clips") { $0 == "4" }
        key("z", .command)
        waitFor("clips") { $0 == "2" }
        scrub(to: 0)
        key("i")
        waitFor("range") { $0 == "0-12000000000" }
        key(XCUIKeyboardKey.rightArrow.rawValue, .shift)
        waitFor("playhead_ns") { $0 == "1000000000" }
        key("o")
        waitFor("range") { $0 == "0-1000000000" }
        key("n")
        waitFor("snapping") { $0 == "0" }
        key("n")
        waitFor("snapping") { $0 == "1" }
        let px = int("px_per_sec")
        key("=", .command)
        waitFor("px_per_sec") { (Int64($0) ?? 0) > px }
        key("-", .command)
        waitFor("px_per_sec") { (Int64($0) ?? 0) <= px }
    }

    /// T adds text and opens its tool; ⌘C/⌘V, ⌘D and ⌘X work on it; B adds a blur box, Z a zoom and D arms drawing; and
    /// while the text's field has focus, letters and Space type into it instead of acting as
    /// editor keys.
    @MainActor
    func testTextKeysAndTypingInAField() {
        launchEditor()
        waitForFirstFrame()
        key("t")
        waitFor("text") { $0 == "1" }
        XCTAssertTrue(
            app.descendants(matching: .any)["panel-text"].firstMatch.waitForExistence(timeout: 20))
        keyUntil("c", .command, "item_clipboard") { $0 == "1" }
        key("v", .command)
        waitFor("text") { $0 == "2" }
        key("d", .command)
        waitFor("text") { $0 == "3" }
        key("x", .command)
        waitFor("text") { $0 == "2" }
        key("b")
        waitFor("boxes") { $0 == "1" }
        key("z")
        waitFor("zooms") { $0 == "1" }
        key("d")
        waitFor("drawing") { $0 == "1" }
        key("t")
        waitFor("text") { $0 == "3" }

        let field = app.descendants(matching: .any)["text-content"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        if !field.isHittable, app.buttons["panel-done"].exists {
            // On a phone the sheet is raised so the field can be reached.
            let panel = app.descendants(matching: .any)["panel-text"].firstMatch
            panel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(
                CGVector(dx: 0, dy: -8)
            )
            .press(
                forDuration: 0.1,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        field.tap()
        let revision = int("revision")
        for k in [" ", "s", "t", "b"] { key(k) }
        waitFor("revision") { (Int64($0) ?? 0) > revision }
        let s = state()
        XCTAssertEqual(s["clips"], "1", "S split the clip while typing")
        XCTAssertEqual(s["text"], "3", "T added text while typing")
        XCTAssertEqual(s["boxes"], "1", "B added a box while typing")
        XCTAssertEqual(s["playing"], "0", "Space played while typing")
        let typed = (field.value as? String ?? "").lowercased()
        XCTAssertTrue(typed.contains(" stb"), "the keys did not type into the field: \(typed)")
    }

    /// A text this close to the end is shorter than one step of its duration sliders.
    @MainActor
    func testTextAddedJustBeforeTheEnd() {
        launchEditor(["-scSeek", "5.95"])
        waitForFirstFrame()
        key("t")
        waitFor("text") { $0 == "1" }
        let duration = app.sliders["text-anim-in-duration"].firstMatch
        XCTAssertTrue(duration.waitForExistence(timeout: 20))
        XCTAssertFalse(duration.isEnabled, "there is nothing to choose")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// An edit happens once a press, also when the app is busy past UIKit's key repeat delay. The
    /// simulator rarely gets into the repeat, so `keys_seen` checks what prevents it.
    @MainActor
    func testASlowAppDoesNotRepeatAnEditKey() {
        launchEditor(["-scSlowKeys", "1"])
        waitForFirstFrame()
        for n in 1...3 {
            key("t")
            waitFor("text") { $0 == String(n) }
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertEqual(state()["text"], String(n), "one press added more than one text")
            XCTAssertEqual(state()["keys_seen"], String(n), "the watcher missed a key press")
        }
        keyUntil("c", .command, "item_clipboard") { $0 == "1" }
        key("z", .command)
        waitFor("text") { $0 == "2" }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(state()["text"], "2", "one ⌘Z undid more than one step")
    }

    /// The Mac's ⌘L: back to the Library from the editor.
    @MainActor
    func testCommandLGoesToTheLibrary() {
        launchEditor()
        waitForFirstFrame()
        for _ in 0..<3 where !app.navigationBars["Library"].exists {
            key("l", .command)
            _ = app.navigationBars["Library"].waitForExistence(timeout: 8)
        }
        XCTAssertTrue(app.navigationBars["Library"].exists, "⌘L opens the Library")
    }
}
