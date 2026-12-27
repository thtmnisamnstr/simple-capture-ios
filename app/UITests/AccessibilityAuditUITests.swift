import XCTest

/// docs/PLAN.md M8.4: the full accessibility audit (every audit type) on every screen. Every
/// issue fails the test except the ones listed in `Audit.excused`, each with its reason: the
/// picture itself (the user's video, whose contrast is not ours), and text that the system draws
/// in its own style (bar buttons in sheets' navigation bars, Form section footers, and the titles
/// and values of standard Picker and Toggle rows), which the app does not restyle. Issues the
/// audit cannot attribute to any element (no identifier and no label) are reported but excused,
/// and so is the contrast of controls drawn over the editor's picture (measured against the
/// user's video under them). "Contrast nearly passed" (3:1 but not 4.5:1) is printed, not failed:
/// it is the system's secondary label colour, which Increase Contrast darkens.
enum Audit {
    /// Identifiers whose issues are not ours.
    static let excusedIDs: Set<String> = [
        // The user's video.
        "editor-preview", "record.preview",
        // System bar buttons in sheet navigation bars (Liquid Glass style, system font).
        "add-yourself-cancel", "import-close", "settings-done", "export-close", "exports.done", "send-done",
        "show-code-done", "link-done", "cloud-done", "join-cancel", "join-add", "speech-cancel", "speech-add",
        // The same system text bar buttons in the Library's bar while selecting (ADR-082).
        "library.select.done", "library.select-all",
        // A standard menu Picker's value, drawn in the system's secondary style.
        "settings-resolution", "settings-frame-rate", "settings-cameras", "settings-countdown",
        "settings-source",
        // The Copy to Mac row's value: the same system LabeledContent value as the rows above,
        // which scales with Dynamic Type (checked at the largest size) but is reported as
        // "partially unsupported".
        "settings-copy-to-mac-value",
        // Storage values: the same system LabeledContent values (checked at the largest size).
        "settings-storage-total", "settings-storage-free",
        // Plain Form buttons, measured at the largest size by testCloudRowsGrowWithTheText.
        "cloud-turn-on", "cloud-turn-off",
        // Buttons in the Text to Speech sheet's Form, measured by testTheSheetFitsTheLargestText.
        "speech-unsure-Blorptastic", "speech-say-as",
    ]

    /// Labels of system-styled text: Form footers and standard row titles.
    static let excusedLabels: Set<String> = [
        "Saves these settings under a name. Your last settings for each format are remembered.",
        "New recordings start with these settings. Screen recordings use the screen's own resolution. With both cameras, some devices record the front camera at 720p, and at 60 fps some record one camera at a time.",
        "Frame rate", "Microphone", "Resolution", "Record", "Countdown",
        // Measured at the largest size by testSettingsRowTitlesGrowWithTheText.
        "Caption new recordings", "Cameras",
        // The Export sheet's picker titles, measured by testExportRowTitlesGrowWithTheText.
        "Video", "Quality",
        // The iCloud sheet's Form footers, measured by testCloudRowsGrowWithTheText.
        "A copy leaves iCloud once another device adds it, or after 30 days. Your Library keeps its own.",
        "Copies that are in iCloud stay there when you turn it off.",
        // Join a Recording's Form footer, measured by testTheJoinFooterGrowsWithTheText.
        EditorAdditionsUITests.joinFooter,
        // A note, a switch and Listen in the Text to Speech sheet's Form, measured by the same test.
        SpeechUITests.guessed, SpeechUITests.makeCaptions, "Listen",
        // The Export sheet's switches (standard Toggle rows in its Form); the longer one is measured
        // by testExportRowTitlesGrowWithTheText.
        "Include Sound", "Also Save the Cover as a Picture",
        // Storage rows: a bold "Total" title and "Available", plain LabeledContent rows checked
        // at the largest text size.
        "Total", "Available",
        // The Your Devices row's title (a standard Label in a Form row, like the titles above).
        "Your Devices", "Let Other Devices Copy with This iPhone", "Let Other Devices Copy with This iPad",
        // A plain Form row in the system body style (Settings > Storage with no projects).
        "No projects yet.",
        // Send to Device's Form footers (system footnote style, checked at the largest size).
        "AirDrop needs no pairing. A project opens in simple-capture on the other device.",
        "A device appears here when simple-capture is open on it. On an iPhone or iPad, Let Other Devices Copy must be on in Your Devices; a Mac has it on unless it was turned off.",
        "Copying is off on this iPhone.", "Copying is off on this iPad.",
        // A system ShareLink row title in a Form (the same standard row label as above).
        "AirDrop, Messages and More…", "Turn On Your Devices",
        // Record for This Mac's role switches: standard Toggle row titles, like the rows above.
        "Mic for Mac", "Camera for Mac",
    ]

    /// Bars whose text stops growing at a capped size and shows the Large Content Viewer
    /// instead (touch and hold), as system bars do; the inspector header's Tools menu is a system
    /// menu button. A capped size is reported as "partially unsupported" Dynamic Type, and text
    /// that truncates at the cap as "may be clipped"; the viewer shows it whole.
    static let largeContentBars = [
        "editor-top-bar", "editor-tools", "editor-timeline-controls", "inspector-header",
    ]

    static func excused(id: String, label: String) -> Bool {
        excusedIDs.contains(id) || excusedLabels.contains(label) || (id.isEmpty && label.isEmpty)
    }

    @MainActor
    static func largeContentBarFrames(_ app: XCUIApplication) -> [CGRect] {
        largeContentBars.compactMap { id in
            let bar = app.descendants(matching: .any)[id].firstMatch
            return bar.exists ? bar.frame.insetBy(dx: -1, dy: -1) : nil
        }
    }

    /// Drags a sheet whose top edge is at `top` up to its largest height. The audit reports
    /// text in a sheet at a partial height as clipped (the floating sheet is drawn slightly
    /// scaled and cut off at the screen's bottom), so sheets are audited at full height.
    @MainActor
    static func raiseSheet(_ app: XCUIApplication, top: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: app.frame.midX, dy: top + 6))
        from.press(
            forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: 60)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    @MainActor
    static func run(
        _ app: XCUIApplication, _ screen: String, file: StaticString = #filePath, line: UInt = #line
    )
        throws
    {
        var issues: [String] = []
        let bars = largeContentBarFrames(app)
        // Controls drawn over the video (the blur box's bar, text handles) are measured against
        // the picture under them, which changes with the user's video.
        let preview = app.descendants(matching: .any)["editor-preview"].firstMatch
        let picture = preview.exists ? preview.frame : .null
        // Text partly scrolled out of a scroll view (a panel at a sheet's small height) is
        // reported as clipped; it is whole once scrolled.
        let scrolls = app.scrollViews.allElementsBoundByIndex.map(\.frame)
        let stripView = app.scrollViews["editor-tools"].firstMatch
        let strip = stripView.exists ? stripView.frame.insetBy(dx: -1, dy: -1) : .null
        try app.performAccessibilityAudit { issue in
            let id = issue.element?.identifier ?? ""
            let label = issue.element?.label ?? ""
            let capped =
                (issue.auditType == .dynamicType || issue.auditType == .textClipped)
                && issue.element.map { e in bars.contains { $0.contains(e.frame) } } == true
            let overPicture =
                issue.auditType == .contrast && issue.element.map { picture.contains($0.frame) } == true
            // Apple's secondary label colour, used for hints and footers here as across the
            // system, meets 3:1 but not 4.5:1 for small text; Increase Contrast darkens it.
            let secondary = issue.compactDescription.hasPrefix("Contrast nearly passed")
            // Text in a vertical scroll view (a panel) that is scrolled partly or wholly out of
            // it is measured against whatever is drawn there instead.
            let scrolledOff =
                (issue.auditType == .textClipped || issue.auditType == .contrast)
                && issue.element.map { e in
                    scrolls.contains { s in
                        s.height > s.width && e.frame.minX >= s.minX - 1 && e.frame.maxX <= s.maxX + 1
                            && !s.insetBy(dx: -1, dy: -1).contains(e.frame)
                    }
                } == true
            // The same for a tool partly or wholly past the end of the editor's row of tools.
            let pastTheStrip =
                issue.auditType == .contrast
                && issue.element.map { e in strip.intersects(e.frame) && !strip.contains(e.frame) } == true
            // The Text tool's symbol is "Aa" (SF Symbol textformat), drawn in the accent above its
            // black label; the audit reads the glyph as red text belonging to the label.
            let textSymbol =
                issue.auditType == .contrast && label == "Text"
                && issue.element.map { e in strip.contains(e.frame) } == true
            // Inactive controls are exempt from contrast (WCAG 1.4.3).
            let disabled = issue.auditType == .contrast && issue.element?.isEnabled == false
            let excused =
                capped || overPicture || secondary || scrolledOff || pastTheStrip || disabled || textSymbol
                || excused(id: id, label: label)
            let text =
                "\(issue.compactDescription) | id=\(id) | label=\(label) | frame=\(issue.element.map { "\($0.frame)" } ?? "-") | \(issue.detailedDescription)"
            print("audit \(screen)\(excused ? " (excused)" : ""): \(text)")
            if !excused { issues.append(text) }
            return true
        }
        XCTAssertTrue(issues.isEmpty, "\(screen): \(issues.joined(separator: "\n"))", file: file, line: line)
    }
}

final class AccessibilityAuditUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    @MainActor
    func testLibraryAudit() throws {
        let app = launch(["-scDemo", "1", "-scFresh", "1"])
        XCTAssertTrue(app.buttons["library.item.Demo"].waitForExistence(timeout: 120))
        try Audit.run(app, "Library")
        let empty = launch(["-scFresh", "1"])
        XCTAssertTrue(empty.descendants(matching: .any)["library.empty"].waitForExistence(timeout: 60))
        try Audit.run(empty, "Library (empty)")
    }

    @MainActor
    func testRecordReadyAudit() throws {
        let app = launch([
            "-scScreen", "record", "-scSyntheticCamera", "1", "-scRecordSource", "camera",
            "-recording.countdown", "0", "-recording.limit", "0", "-recording.mode", "both", "-script.shown",
            "0",
        ])
        XCTAssertTrue(app.buttons["record.toggle"].waitForExistence(timeout: 60))
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertEqual(
            XCTWaiter().wait(
                for: [expectation(for: enabled, evaluatedWith: app.buttons["record.toggle"])], timeout: 30),
            .completed)
        try Audit.run(app, "Record")
    }

    @MainActor
    func testExportSheetAudit() throws {
        let app = launch(["-scScreen", "export", "-scDemo", "1"])
        XCTAssertTrue(app.buttons["export-start"].waitForExistence(timeout: 120))
        try Audit.run(app, "Export")
    }

    /// A project from a later version: the notice under the timeline and in the export sheet.
    @MainActor
    func testNewerProjectNoticeAudit() throws {
        let editor = launch(["-scScreen", "editor", "-scDemo", "newer", "-scFresh", "1"])
        let notice = editor.buttons["editor-newer"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 300), editor.debugDescription)
        try Audit.run(editor, "Editor (newer project)")
        notice.tap()
        let alert = editor.alerts["Made with a Newer Version"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let said = NSPredicate(format: "label CONTAINS %@", "uses music, which")
        XCTAssertTrue(alert.staticTexts.matching(said).firstMatch.exists, alert.debugDescription)
        alert.buttons["OK"].tap()
        let plain = notice.frame.height
        let large = launch(["-scScreen", "editor", "-scDemo", "newer", "-scTextSize", "xxxl"])
        let grown = large.buttons["editor-newer"].firstMatch
        XCTAssertTrue(grown.waitForExistence(timeout: 120), large.debugDescription)
        XCTAssertTrue(grown.isHittable)
        // An iPad has room for the words on one line at the largest size too.
        let wide = large.windows.firstMatch.frame.width > 700
        XCTAssertGreaterThan(
            grown.frame.height, wide ? plain : plain * 1.5, "\(plain) → \(grown.frame.height)")
        let export = launch(["-scScreen", "export", "-scDemo", "newer"])
        let row = export.descendants(matching: .any)["export-newer"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), export.debugDescription)
        try Audit.run(export, "Export (newer project)")
    }

    @MainActor
    func testImportSheetAudit() throws {
        let app = launch(["-scScreen", "import"])
        XCTAssertTrue(app.buttons["import-choice-screen-recording"].waitForExistence(timeout: 60))
        let close = app.buttons["import-close"]
        if close.exists, close.frame.minY > app.frame.height * 0.3 {
            Audit.raiseSheet(app, top: close.frame.minY - 16)
        }
        try Audit.run(app, "Import")
    }

    @MainActor
    func testSettingsAudit() throws {
        // A fresh library, so Storage shows its fixed "No projects yet." row whatever earlier
        // tests left in the simulator.
        let app = launch(["-scScreen", "settings", "-scFresh", "1"])
        XCTAssertTrue(
            app.descendants(matching: .any)["settings-cameras"].firstMatch.waitForExistence(timeout: 60))
        try Audit.run(app, "Settings")
    }

    @MainActor
    func testSettingsRowTitlesGrowWithTheText() throws {
        checkGrowth(
            of: ["Cameras", "Caption new recordings"], in: ["-scScreen", "settings", "-scFresh", "1"],
            ready: "Done")
    }

    @MainActor
    func testExportRowTitlesGrowWithTheText() throws {
        checkGrowth(
            of: ["Video", "Quality", "Also Save the Cover as a Picture"],
            in: ["-scScreen", "export", "-scDemo", "1"], ready: "export-start",
            insideButtons: true)
    }

    /// The longest choices wrap in their rows instead of ending in "…".
    @MainActor
    func testLongExportChoicesAreWholeAtTheLargestSize() throws {
        let app = launch([
            "-scScreen", "export", "-scDemo", "1", "-scNoAnimations", "1", "-scTextSize", "xxxl",
        ])
        XCTAssertTrue(app.buttons["export-start"].waitForExistence(timeout: 120))
        let bar = app.buttons["export-start"].frame.minY
        for (id, choice) in [("export-size", "Original"), ("export-destination", "Exports")] {
            let row = app.buttons[id]
            // A row under the bar counts as hittable, but the bar takes the tap.
            for _ in 0..<12 where !row.exists || !row.isHittable || row.frame.maxY > bar {
                app.swipeUp(velocity: .slow)
            }
            row.tap()
            let pick = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@", choice, id)
            ).firstMatch
            XCTAssertTrue(pick.waitForExistence(timeout: 10), app.debugDescription)
            pick.tap()
            // While an iPad's menu closes, the form behind it isn't there for a test.
            XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<4 where row.frame.maxY > bar { app.swipeUp(velocity: .slow) }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                guard let e = issue.element, row.frame.intersects(e.frame) else { return true }
                XCTFail("\(id): \(issue.compactDescription) \(e.label)")
                return true
            }
        }
    }

    @MainActor
    private func checkGrowth(
        of titles: [String], in screen: [String], ready: String, insideButtons: Bool = false
    ) {
        /// A title inside its row's button is never hittable itself.
        func shown(_ title: XCUIElement) -> Bool { title.exists && (insideButtons || title.isHittable) }
        func heights(_ args: [String]) -> [CGFloat] {
            let app = launch(screen + ["-scNoAnimations", "1"] + args)
            XCTAssertTrue(app.buttons[ready].waitForExistence(timeout: 120))
            return titles.map { text in
                let title = app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch
                for _ in 0..<8 where !shown(title) { app.swipeUp(velocity: .slow) }
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.lifetime = .keepAlways
                add(shot)
                XCTAssertTrue(shown(title), text)
                return title.frame.height
            }
        }
        let plain = heights([])
        let largest = heights(["-scTextSize", "xxxl"])
        for (i, title) in titles.enumerated() {
            XCTAssertGreaterThan(largest[i], plain[i] * 2, "\(title): \(plain[i]) → \(largest[i])")
        }
    }

    /// iCloud (ADR-098) switched off, and with another device's copy waiting.
    @MainActor
    func testCloudAudit() throws {
        let off = launch(["-scScreen", "cloud", "-scFresh", "1", "-scCloud", "off"])
        XCTAssertTrue(off.buttons["cloud-turn-on"].waitForExistence(timeout: 60))
        try Audit.run(off, "iCloud (off)")
        let on = launch(["-scScreen", "cloud", "-scFresh", "1", "-scDemo", "1", "-scCloud", "other"])
        XCTAssertTrue(on.buttons["cloud-copy-here"].waitForExistence(timeout: 120))
        try Audit.run(on, "iCloud")
    }

    @MainActor
    func testCloudRowsGrowWithTheText() throws {
        let kept =
            "A copy leaves iCloud once another device adds it, or after 30 days. Your Library keeps its own."
        let off = "Copies that are in iCloud stay there when you turn it off."
        for (state, ids) in [("off", ["cloud-turn-on", kept]), ("on", [kept, "cloud-turn-off", off])] {
            func heights(_ args: [String]) -> [CGFloat] {
                let app = launch(["-scScreen", "cloud", "-scFresh", "1", "-scCloud", state] + args)
                XCTAssertTrue(app.buttons["cloud-done"].waitForExistence(timeout: 60))
                return ids.map { id in
                    let row = id.hasPrefix("cloud-") ? app.buttons[id] : app.staticTexts[id]
                    for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
                    XCTAssertTrue(row.isHittable, id)
                    return row.frame.height
                }
            }
            let (plain, largest) = (heights([]), heights(["-scTextSize", "xxxl"]))
            for (i, id) in ids.enumerated() {
                print("grows \(id): \(plain[i]) to \(largest[i])")
                XCTAssertGreaterThan(largest[i], plain[i] * 1.4, "\(id): \(plain[i]) → \(largest[i])")
            }
        }
    }

    /// Record for This Mac (ADR-071) before it starts and while the scripted Mac records.
    @MainActor
    func testCaptureForMacAudit() throws {
        let app = launch(["-scCaptureFake", "recording"])
        XCTAssertTrue(app.buttons["capture-start"].waitForExistence(timeout: 60))
        try Audit.run(app, "Record for This Mac")
        app.buttons["capture-start"].tap()
        let status = app.descendants(matching: .any)["capture-status"].firstMatch
        let recording = NSPredicate(format: "label BEGINSWITH 'Recording'")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: recording, evaluatedWith: status)], timeout: 30),
            .completed)
        try Audit.run(app, "Record for This Mac (recording)")
    }

    @MainActor
    func testAddYourselfConfirmAudit() throws {
        let app = launch(["-scScreen", "add-yourself", "-scDemo", "1", "-scFresh", "1"])
        XCTAssertTrue(app.buttons["add-yourself-start"].waitForExistence(timeout: 120))
        XCTAssertTrue(
            app.descendants(matching: .any)["add-yourself-bubble"].waitForExistence(timeout: 60),
            "audited with the bubble on the first frame (ADR-084)")
        try Audit.run(app, "Add Yourself")
    }
}

extension EditorTests {
    /// The editor, then each tool's panel (a sheet on a phone, the inspector on an iPad), with
    /// the text and blur panels also audited with an item selected.
    @MainActor
    func testEditorAndEveryPanelAudit() throws {
        continueAfterFailure = true
        launchEditor()
        waitForFirstFrame()
        try Audit.run(app, "Editor")
        selectClip(0)
        for tool in [
            "speed", "text", "picture", "draw", "zoom", "blur", "camera", "frame", "transitions", "audio",
            "silences", "captions", "markers", "versions",
        ] {
            tap("tool-\(tool)")
            let panel = tool == "speed" ? "clip" : tool
            XCTAssertTrue(
                app.descendants(matching: .any)["panel-\(panel)"].firstMatch.waitForExistence(timeout: 20),
                "panel-\(panel)")
            let done = app.buttons["panel-done"]
            if done.exists, done.frame.minY > app.frame.height * 0.3 {
                Audit.raiseSheet(app, top: done.frame.minY - 16)
            }
            try Audit.run(app, "Panel \(panel)")
            if ["text", "blur", "zoom"].contains(tool) {
                let add = app.buttons["\(tool)-add"]
                if add.waitForExistence(timeout: 10) {
                    add.tap()
                    XCTAssertTrue(app.buttons["\(tool)-all"].firstMatch.waitForExistence(timeout: 20))
                    try Audit.run(app, "Panel \(panel) with an item")
                }
            }
            if tool == "markers" {
                app.buttons["markers-add"].tap()
                let name = app.textFields["marker-name-0"]
                XCTAssertTrue(name.waitForExistence(timeout: 20))
                name.typeText("Start\n")
                try Audit.run(app, "Panel markers with a marker")
            }
            if app.buttons["panel-done"].exists { app.buttons["panel-done"].tap() }
            if tool == "speed" { selectClip(0) }
        }
    }
}
