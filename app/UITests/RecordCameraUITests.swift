import XCTest

/// iOS ADR-113 on the synthetic camera: several clips in one take, the length limit, and the
/// camera's zoom, focus, light and steadying.
final class RecordCameraUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments =
            [
                "-scScreen", "record", "-scSyntheticCamera", "1", "-scRecordSource", "camera",
                "-recording.countdown", "0", "-recording.steadiness", "standard",
                "-script.shown", "0",
            ] + (extra.contains("-recording.mode") ? [] : ["-recording.mode", "both"])
            + (extra.contains("-recording.limit") ? [] : ["-recording.limit", "0"]) + extra
        app.launch()
        let toggle = app.buttons["record.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        wait(toggle, "isEnabled == true", timeout: 30)
    }

    @MainActor
    private func wait(
        _ e: XCUIElement, _ format: String, _ args: CVarArg..., timeout: TimeInterval = 20,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let p = NSPredicate(format: format, argumentArray: args)
        let r = XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: e)], timeout: timeout)
        XCTAssertEqual(
            r, .completed, "\(format) \(args): \(e.debugDescription.prefix(400))", file: file, line: line)
    }

    @MainActor
    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func status(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let s = app.staticTexts["record.status"]
        XCTAssertTrue(s.waitForExistence(timeout: 20), file: file, line: line)
        wait(s, "label == %@", label, file: file, line: line)
    }

    @MainActor
    private func choose(_ menu: String, _ item: String) {
        app.buttons[menu].tap()
        let b = app.buttons[item].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 10), "\(item) in \(menu)")
        b.tap()
    }

    @MainActor
    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        add(XCTAttachment(data: png, uniformTypeIdentifier: "public.png"))
        guard let dir = ProcessInfo.processInfo.environment["SC_SHOT_DIR"], !dir.isEmpty else { return }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// The take's clips on the timeline: how long each is in the file, and its speed.
    private func clips(_ project: AppProjects) throws -> [(ns: Int64, speed: Double)] {
        let data = try Data(contentsOf: project.url.appendingPathComponent("project.json"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let clips = try XCTUnwrap((json["edl"] as? [String: Any])?["clips"] as? [[String: Any]])
        return try clips.map { c in
            let from = try XCTUnwrap(c["src_in_rec_ns"] as? Int64)
            let to = try XCTUnwrap(c["src_out_rec_ns"] as? Int64)
            let s = try XCTUnwrap(c["speed"] as? [String: Double])
            return (to - from, (s["num"] ?? 0) / (s["den"] ?? 1))
        }
    }

    @MainActor
    func testClipsAreRecordedDeletedAndOpenedAsOneVideo() throws {
        let before = Set(try AppProjects.all().map(\.name))
        launch()
        shot("record-ready")
        XCTAssertFalse(any("record.clips").exists, "nothing to show before there are clips")
        app.buttons["record.toggle"].tap()
        status("Recording")
        sleep(2)
        app.buttons["record.pause"].tap()
        status("Paused")
        XCTAssertTrue(any("record.lineup").waitForExistence(timeout: 10), "the last frame's outline")
        shot("record-lineup")
        app.buttons["record.lineup.toggle"].tap()
        XCTAssertTrue(any("record.lineup").waitForNonExistence(timeout: 5))
        app.buttons["record.lineup.toggle"].tap()

        choose("record.speed", "Slow, 0.5×")
        wait(app.buttons["record.speed"], "value == %@", "Slow, 0.5×")
        app.buttons["record.pause"].tap()
        status("Recording")
        XCTAssertFalse(any("record.lineup").exists, "only between clips")
        sleep(2)
        app.buttons["record.pause"].tap()
        status("Paused")
        wait(any("record.clips"), "value == %@", "2")
        shot("record-clips")

        choose("record.speed", "Fast, 2×")
        app.buttons["record.pause"].tap()
        status("Recording")
        sleep(2)
        app.buttons["record.pause"].tap()
        status("Paused")
        wait(any("record.clips"), "value == %@", "3")
        app.buttons["record.clip.delete"].tap()
        let sure = app.buttons["record.clip.delete.confirm"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 10))
        shot("record-delete")
        sure.tap()
        wait(any("record.clips"), "value == %@", "2")

        app.buttons["record.toggle"].tap()
        XCTAssertTrue(app.otherElements["record.screen"].waitForNonExistence(timeout: 60))
        let take = try XCTUnwrap(try AppProjects.all().first { !before.contains($0.name) })
        let clips = try clips(take)
        XCTAssertEqual(clips.map(\.speed), [1, 0.5], "the deleted clip is not on the timeline")
        for c in clips { XCTAssertGreaterThan(c.ns, 1_000_000_000) }
        app.terminate()
    }

    @MainActor
    func testATakeStopsAtItsLengthAndGoesOnAfterADelete() throws {
        launch(["-recording.limit", "15"])
        XCTAssertEqual(app.buttons["record.limit"].value as? String, "15 Seconds")
        choose("record.speed", "Slow, 0.3×")
        app.buttons["record.toggle"].tap()
        status("Recording")
        XCTAssertTrue(any("record.clips").waitForExistence(timeout: 5), "the bar fills towards the limit")
        // 15 seconds at 0.3× are 4.5 seconds of recording.
        XCTAssertTrue(any("record.full").waitForExistence(timeout: 30))
        status("Paused")
        XCTAssertFalse(app.buttons["record.pause"].isEnabled)
        shot("record-full")
        app.buttons["record.clip.delete"].tap()
        let sure = app.buttons["record.clip.delete.confirm"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 10))
        sure.tap()
        // It was the only clip, so the take is gone and the screen is ready for a new one.
        wait(app.buttons["record.toggle"], "label == %@", "Record")
        app.terminate()
    }

    @MainActor
    func testZoomFocusExposureLightAndSteadying() throws {
        launch(["-recording.mode", "back"])
        app.buttons["record.zoom.2"].tap()
        wait(app.buttons["record.zoom.2"], "isSelected == true")
        let preview = any("record.preview")
        wait(preview, "value == %@", "2×")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        XCTAssertTrue(any("record.focus").waitForExistence(timeout: 5))
        let sun = any("record.exposure")
        XCTAssertEqual(sun.value as? String, "Normal")
        shot("record-focus")
        let middle = sun.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -40)))
        wait(sun, "value BEGINSWITH %@", "+")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).press(forDuration: 1.2)
        let locked = app.buttons["record.focus.unlock"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        shot("record-locked")
        locked.tap()
        XCTAssertTrue(any("record.focus").waitForNonExistence(timeout: 5))

        let light = app.buttons["record.light"]
        light.tap()
        wait(light, "value == %@", "On")
        choose("record.steady", "Strong")
        wait(app.buttons["record.steady"], "value == %@", "Strong")
        shot("record-tools")

        app.buttons["record.toggle"].tap()
        status("Recording")
        XCTAssertFalse(app.buttons["record.steady"].exists, "set before the take")
        app.buttons["record.zoom.1"].tap()
        wait(app.buttons["record.zoom.1"], "isSelected == true")
        light.tap()
        wait(light, "value == %@", "Off")
        shot("record-recording")
        app.buttons["record.toggle"].tap()
        XCTAssertTrue(app.otherElements["record.screen"].waitForNonExistence(timeout: 60))
        app.terminate()
    }

    /// Every control is on the screen before a take and at its limit. The screen stays as it was
    /// turned when the take began, so each way has its own take.
    @MainActor
    private func fits(_ name: String, _ extra: [String], ready: [String]) throws {
        for (turn, way) in [("upright", UIDeviceOrientation.portrait), ("sideways", .landscapeLeft)] {
            XCUIDevice.shared.orientation = way
            launch(extra + ["-recording.limit", "15"])
            let state = "\(name)-\(turn)"
            shot("\(state)-ready")
            for id in ready + ["record.toggle", "record.speed", "record.limit", "record.zoom.1"] {
                XCTAssertTrue(app.buttons[id].isHittable, "\(state) ready: \(id)")
            }
            try audit("\(state) ready")
            app.buttons["record.toggle"].tap()
            XCTAssertTrue(any("record.full").waitForExistence(timeout: 40))
            shot("\(state)-full")
            for id in ["record.toggle", "record.clip.delete", "record.lineup.toggle", "record.zoom.1"] {
                XCTAssertTrue(app.buttons[id].isHittable, "\(state) full: \(id)")
            }
            // The pill ends 12 points above the thin clip bar, whose touch frame is larger than it.
            let top = app.buttons["record.more"].frame.minY
            let bottom = any("record.clips").frame.midY - 3 - 12
            for id in ["record.status", "record.elapsed"] {
                let frame = app.staticTexts[id].frame
                XCTAssertGreaterThanOrEqual(frame.minY, top - 1, "\(state) full: \(id)")
                XCTAssertLessThanOrEqual(frame.maxY, bottom + 1, "\(state) full: \(id)")
            }
            try audit("\(state) full")
            app.terminate()
        }
    }

    private let choices = ["record.source.camera", "record.mode.both", "record.mode.front"]

    @MainActor
    func testEverythingFits() throws {
        try fits("record-plain", [], ready: choices)
    }

    /// A phone folds the choices into menus; an iPad has room for them.
    @MainActor
    func testEverythingFitsAtTheLargestText() throws {
        let folded = UIDevice.current.userInterfaceIdiom == .phone
        try fits(
            "record-largest", ["-scTextSize", "xxxl"],
            ready: folded ? ["record.sources", "record.modes"] : choices)
    }

    /// The launch argument pins the text size, so what is checked is that the text is whole.
    @MainActor
    private func audit(_ screen: String) throws {
        try app.performAccessibilityAudit(for: [.textClipped, .hitRegion, .sufficientElementDescription]) {
            issue in
            print(
                "audit \(screen): \(issue.compactDescription) \(issue.element?.identifier ?? "-")"
                    + " \(issue.element?.label ?? "-")")
            return issue.element?.identifier == "record.preview"
        }
    }
}
