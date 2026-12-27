import XCTest

/// Text to speech on the demo project with the real voice; `-scQuiet 1` keeps Listen silent.
final class SpeechUITests: EditorM5TestCase {
    static let guessed =
        "Not in the dictionary, so listen first. Tap one to write it the way it sounds:"

    static let makeCaptions = "Make captions from the text"

    private var barTop: CGFloat = 0

    @MainActor
    private func openSheet(_ extra: [String] = []) {
        launchEditor(["-scQuiet", "1"] + extra)
        waitForFirstFrame()
        barTop = app.buttons["editor-undo"].frame.minY
        openTool("audio")
        tapInPanel("audio-add-speech")
        XCTAssertTrue(app.buttons["speech-listen"].waitForExistence(timeout: 30))
    }

    @MainActor
    private var field: XCUIElement { app.descendants(matching: .any)["speech-text"].firstMatch }

    @MainActor
    private func type(_ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func says(
        _ id: String, _ part: String, timeout: TimeInterval = 60, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let e = app.staticTexts[id].firstMatch
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if e.exists, e.label.contains(part) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail(
            "\(id) is \(e.exists ? e.label : "not there"), not \(part)", file: file, line: line)
    }

    /// Scrolls the sheet's list until `id` can be tapped.
    @MainActor
    private func reach(_ id: String) -> XCUIElement {
        let e = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<10 where !e.exists || !e.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(e.isHittable, "\(id): \(app.debugDescription)")
        return e
    }

    /// A synthesized tap on a switch is sometimes dropped on a loaded simulator.
    @MainActor
    private func switchOn(_ id: String) {
        let e = reach(id)
        let on = NSPredicate(format: "value == '1'")
        for _ in 0..<3 where !on.evaluate(with: e) {
            e.switches.firstMatch.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: on, object: e)], timeout: 3)
        }
        XCTAssertEqual(e.value as? String, "1", id)
    }

    @MainActor
    private func number(_ key: String) -> Int { Int(state(.m5)[key] ?? "") ?? -1 }

    @MainActor
    func testATextIsHeardAddedAndItsWordsPlaced() {
        openSheet()
        XCTAssertFalse(app.buttons["speech-add"].isEnabled, "nothing to say yet")
        type("Open the settings first. Then press Blorptastic.")
        says("speech-status", "2 sentences")
        shot("speech-sheet")
        XCTAssertTrue(app.buttons["speech-unsure-Blorptastic"].exists)
        app.buttons["speech-listen"].tap()
        says("speech-status", "2 sentences", timeout: 120)
        XCTAssertEqual(app.buttons["speech-listen"].label, "Listen")
        switchOn("speech-captions")
        shot("speech-sheet-2")
        app.buttons["speech-add"].tap()

        waitFor("sounds", timeout: 180) { $0 == "2" }
        waitFor("said") { $0 == "4" }
        waitFor("texts") { (Int($0) ?? 0) > 0 }
        shot("speech-rows")
        tapInPanel("speech-heard-3")
        tapInPanel("speech-go")
        let (from, to) = (number("sound_from"), number("sound_to"))
        tapInPanel("speech-fit")
        waitFor("sound_to") { Int($0).map { $0 < to && $0 > from } ?? false }
        shot("speech-rows-2")
        undo()
        waitFor("sound_to") { $0 == "\(to)" }
        tapInPanel("speech-heard-3")
        tapInPanel("speech-heard-0")
        tapInPanel("speech-sync")
        waitFor("sound_from") { Int($0).map { $0 > from } ?? false }
        undo()
        waitFor("sound_from") { $0 == "\(from)" }
        // On an iPhone the panel covers the lane.
        if app.frame.width > 700 {
            tapInPanel("speech-heard-1")
            XCTAssertTrue(app.buttons["speech-heard-1"].isSelected)
            app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH 'timeline-voice' AND label CONTAINS 'Then press'")
            ).firstMatch.tap()
            waitFor("said") { $0 == "3" }
            XCTAssertFalse(app.buttons["speech-heard-1"].isSelected, "another sentence, no word chosen")
        }
        undo()
        waitFor("sounds") { $0 == "0" }
        waitFor("texts") { $0 == "0" }
    }

    @MainActor
    func testTheTextIsChangedAndCaptionedLater() {
        openSheet()
        type("Open the settings first.")
        says("speech-status", "1 sentence")
        app.buttons["speech-add"].tap()
        waitFor("sounds", timeout: 180) { $0 == "1" }
        waitFor("said") { $0 == "4" }
        says("speech-captions-status", "No captions from the text yet.")
        tapInPanel("speech-caption")
        waitFor("texts") { $0 == "1" }

        tapInPanel("speech-change")
        XCTAssertTrue(app.navigationBars["Change the Speech"].waitForExistence(timeout: 30))
        XCTAssertEqual(field.value as? String, "Open the settings first.")
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.1)).tap()
        field.typeText(" Then press the button.")
        says("speech-status", "2 sentences")
        app.buttons["speech-add"].tap()
        waitFor("sounds", timeout: 180) { $0 == "2" }
        waitFor("texts") { $0 == "2" }
        undo()
        waitFor("sounds") { $0 == "1" }
        waitFor("texts") { $0 == "1" }
    }

    @MainActor
    func testWhatWasTypedIsKeptAndCanBeSaidAnotherWay() {
        openSheet()
        type("Restart nginx. Привет!")
        says("speech-left-out", "Привет")
        reach("speech-say-as").tap()
        let word = reach("speech-word-0")
        word.tap()
        word.typeText("nginx")
        let says = app.descendants(matching: .any)["speech-says-0"].firstMatch
        says.tap()
        says.typeText("engine x")
        shot("speech-say-as")
        app.buttons["speech-cancel"].tap()
        tapInPanel("audio-add-speech")
        XCTAssertTrue(app.buttons["speech-listen"].waitForExistence(timeout: 30))
        XCTAssertEqual(field.value as? String, "Restart nginx. Привет!")
        XCTAssertEqual(reach("speech-says-0").value as? String, "engine x")
        reach("speech-remove-0").tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["speech-word-0"].firstMatch.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testTheSheetAndTheRowsPassTheAccessibilityAudit() throws {
        openSheet()
        type("Hello there. Then press Blorptastic.")
        says("speech-status", "2 sentences")
        app.buttons["speech-listen"].tap()
        says("speech-status", "2 sentences", timeout: 120)
        if app.keyboards.firstMatch.exists { app.swipeDown(velocity: .slow) }
        try Audit.run(app, "Text to Speech")
        app.buttons["speech-add"].tap()
        waitFor("said", timeout: 180) { $0 == "2" }
        let done = app.buttons["panel-done"]
        if done.exists, done.frame.minY > app.frame.height * 0.3 {
            Audit.raiseSheet(app, top: done.frame.minY - 16)
        }
        tapInPanel("speech-heard-1")
        try Audit.run(app, "A sentence")
    }

    @MainActor
    func testTheSheetFitsTheLargestText() {
        var listen: [CGFloat] = []
        func heights(_ args: [String]) -> [CGFloat] {
            openSheet(["-scNoAnimations", "1"] + args)
            type("Hello there. Blorptastic.")
            says("speech-status", "2 sentences")
            listen.append(reach("speech-listen").frame.height)
            if !args.isEmpty { chooseEmma() }
            let texts = [Self.makeCaptions, Self.guessed].map { text in
                let e = app.staticTexts[text].firstMatch
                for _ in 0..<8 where !e.exists || !e.isHittable { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(e.isHittable, text)
                return e.frame.height
            }
            return texts + ["speech-unsure-Blorptastic", "speech-say-as"].map { reach($0).frame.height }
        }
        let (plain, largest) = (heights([]), heights(["-scTextSize", "xxxl"]))
        for (l, p) in zip(largest, plain) {
            XCTAssertGreaterThan(l, p * 1.4, "\(plain) to \(largest)")
        }
        // At the usual size it is as tall as a button has to be, so any growth is the text's.
        XCTAssertGreaterThan(listen[1], listen[0] + 10, "\(listen)")
        shot("speech-xxxl-2")
        app.buttons["speech-add"].tap()
        waitFor("said", timeout: 180) { $0 == "2" }
        tapInPanel("speech-heard-1")
        shot("speech-xxxl-3")
        XCTAssertEqual(
            app.buttons["editor-undo"].frame.minY, barTop, accuracy: 1, "the new lane pushes nothing up")
        scrollTo(app.buttons["speech-fit"])
        XCTAssertTrue(app.buttons["speech-fit"].isHittable)
        shot("speech-xxxl-4")
    }

    @MainActor
    private func chooseEmma() {
        shot("speech-xxxl")
        reach("speech-voice").tap()
        let emma = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Emma'")).firstMatch
        XCTAssertTrue(emma.waitForExistence(timeout: 10))
        shot("speech-voices")
        let menu = app.collectionViews.containing(NSPredicate(format: "label BEGINSWITH 'Bella'")).firstMatch
        for _ in 0..<8 where !emma.isHittable { menu.swipeUp(velocity: .slow) }
        emma.tap()
        let row = app.buttons["speech-voice"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.value as? String, "Emma (British woman)")
        shot("speech-voice-chosen")
    }
}
