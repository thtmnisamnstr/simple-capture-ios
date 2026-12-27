import XCTest

/// docs/PLAN.md M2.6 and M2.7 on the synthetic camera: the whole Record flow, and a take cut
/// short by killing the app comes back as Recovered.
///
/// The app is launched straight onto the Record screen (`-scScreen record`, the root view's
/// launch-argument router) with the synthetic source (`-scSyntheticCamera 1`). The takes are
/// checked on disk in the app's Documents folder, which a simulator test runner can read.
final class RecordFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-scScreen", "record", "-scSyntheticCamera", "1", "-scRecordSource", "camera",
                "-recording.countdown", "0", "-recording.limit", "0", "-script.shown", "0",
            ]
            // The app remembers the cameras an earlier test chose.
            + (extra.contains("-recording.mode") ? [] : ["-recording.mode", "both"]) + extra
        app.launch()
        return app
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 20) -> Bool {
        let p = NSPredicate(format: "label == %@", label)
        return XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: element)], timeout: timeout)
            == .completed
    }

    @MainActor
    func testRecordPauseResumeStopHandsTheTakeOn() throws {
        let before = Set(try AppProjects.all().map(\.name))
        let app = launch()
        let screen = app.otherElements["record.screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 30), "the Record screen opens")
        let toggle = app.buttons["record.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        XCTAssertTrue(waitForLabel(toggle, "Record"))
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: toggle)], timeout: 30), .completed
        )
        XCTAssertTrue(app.buttons["record.mode.both"].exists, "Both is offered with two cameras")
        XCTAssertTrue(app.buttons["record.mic"].exists)
        let bubble = app.descendants(matching: .any).matching(identifier: "record.bubble").firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "the other camera is a bubble")
        toggle.tap()
        let status = app.staticTexts["record.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        XCTAssertTrue(waitForLabel(status, "Recording"))
        XCTAssertFalse(app.buttons["record.close"].exists, "no Close while recording")
        XCTAssertFalse(app.buttons["record.mode.both"].exists, "the mode is fixed while recording")
        sleep(3)

        let pause = app.buttons["record.pause"]
        XCTAssertEqual(pause.label, "Pause recording")
        pause.tap()
        XCTAssertTrue(waitForLabel(status, "Paused"))
        let elapsed = app.staticTexts["record.elapsed"]
        let frozen = elapsed.value as? String
        sleep(2)
        XCTAssertEqual(elapsed.value as? String, frozen, "elapsed time stands still while paused")
        XCTAssertEqual(pause.label, "Resume recording")
        pause.tap()
        XCTAssertTrue(waitForLabel(status, "Recording"))
        sleep(2)

        XCTAssertEqual(toggle.label, "Stop recording")
        toggle.tap()
        XCTAssertTrue(screen.waitForNonExistence(timeout: 60), "onDone took the finished take to the editor")

        let added = try AppProjects.all().filter { !before.contains($0.name) }
        XCTAssertEqual(added.count, 1, "one new project in the Library folder")
        let take = try XCTUnwrap(added.first)
        XCTAssertTrue(take.name.hasSuffix(" Recording.sc"))
        XCTAssertEqual(try take.state(), "finalized")
        app.terminate()
    }

    @MainActor
    func testATakeCutShortByKillingTheAppIsRecovered() throws {
        let before = Set(try AppProjects.all().map(\.name))
        let app = launch(["-scRecordStart", "1"])
        let status = app.staticTexts["record.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        XCTAssertTrue(waitForLabel(status, "Recording"))
        sleep(3)
        let added = try AppProjects.all().filter { !before.contains($0.name) }
        XCTAssertEqual(added.count, 1)
        let take = try XCTUnwrap(added.first)
        XCTAssertEqual(try take.state(), "recording", "the project exists before the take ends")

        app.terminate()
        XCTAssertEqual(try take.state(), "recording", "killed mid-take: nothing finalized it")

        let again = XCUIApplication()
        again.launchArguments = ["-scScreen", "library"]
        again.launch()
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, (try? take.state()) != "recovered" {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertEqual(try take.state(), "recovered", "the launch's recovery scan marks it for the Library")
        again.terminate()
    }

    /// The Settings default (`recording.mode`, here from the launch arguments' UserDefaults
    /// domain, which is not saved) chooses the cameras the screen opens with.
    @MainActor
    func testTheScreenOpensWithTheSettingsCameras() throws {
        let app = launch(["-recording.mode", "back"])
        let toggle = app.buttons["record.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: toggle)], timeout: 30), .completed
        )
        XCTAssertTrue(app.buttons["record.mode.back"].isSelected, "Back camera, as Settings says")
        XCTAssertFalse(app.buttons["record.mode.both"].isSelected)
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "record.bubble").firstMatch.exists,
            "one camera: no bubble")
        app.terminate()
    }

    /// ADR-102: write a script, record, and it scrolls by itself; the recording does not hold it.
    @MainActor
    func testTheScriptScrollsWhileRecording() throws {
        let app = launch(["-script.size", "40", "-script.speed", "80"])
        let toggle = app.buttons["record.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        app.buttons["script.toggle"].tap()
        let write = app.buttons["script.write"]
        let edit = app.buttons["script.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        (write.exists ? write : edit).tap()
        let field = app.descendants(matching: .any)["script.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText((1...14).map { "Line \($0) of what I say. " }.joined())
        app.buttons["script.done"].tap()

        let text = app.staticTexts["script.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        attach(app, "script-ready")
        let before = text.frame.minY
        toggle.tap()
        XCTAssertTrue(waitForLabel(app.staticTexts["record.status"], "Recording"))
        sleep(3)
        XCTAssertLessThan(text.frame.minY, before - 20, "the script scrolls while recording")
        XCTAssertFalse(edit.exists, "no editing during a take")
        attach(app, "script-recording")
        app.buttons["record.pause"].tap()
        XCTAssertTrue(waitForLabel(app.staticTexts["record.status"], "Paused"))
        sleep(1)
        let paused = text.frame.minY
        sleep(1)
        XCTAssertEqual(text.frame.minY, paused, accuracy: 0.5, "it stops with the recording")
        app.terminate()
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTheReadyScreenPassesTheAccessibilityAudit() throws {
        let app = launch()
        let toggle = app.buttons["record.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation(for: enabled, evaluatedWith: toggle)], timeout: 30), .completed
        )
        try app.performAccessibilityAudit(for: [.dynamicType, .hitRegion, .sufficientElementDescription]) {
            issue in
            // Text inside the camera preview is not ours; nothing else is excused.
            issue.element?.identifier == "record.preview"
        }
        app.terminate()
    }
}

/// The app's Documents folder, found from the UI test runner through the simulator's container
/// metadata (the runner and the app are siblings under Containers/Data/Application).
struct AppProjects {
    static let bundleID = "com.simplecapture.desktop"

    let url: URL
    var name: String { url.lastPathComponent }

    func state() throws -> String {
        let data = try Data(contentsOf: url.appendingPathComponent("project.json"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["state"] as? String ?? ""
    }

    static func documents() throws -> URL {
        let fm = FileManager.default
        let apps = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        for c in try fm.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil) {
            let meta = c.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let dict = NSDictionary(contentsOf: meta),
                dict["MCMMetadataIdentifier"] as? String == bundleID
            else { continue }
            return c.appendingPathComponent("Documents", isDirectory: true)
        }
        throw NSError(
            domain: "AppProjects", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "no container for \(bundleID) next to \(apps.path)"])
    }

    static func all() throws -> [AppProjects] {
        let docs = try documents()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: docs.path)) ?? []
        return names.filter { $0.hasSuffix(".sc") }.map {
            AppProjects(url: docs.appendingPathComponent($0, isDirectory: true))
        }
    }
}
