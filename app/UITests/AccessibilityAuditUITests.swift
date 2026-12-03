import XCTest

/// docs/PLAN.md M8.4: the full accessibility audit (every audit type) on every screen. Only
/// issues on the picture itself are excused (the editor preview and the camera preview show the
/// user's video, whose contrast is not ours); everything else fails the test.
enum Audit {
    static let content: Set<String> = ["editor-preview", "record.preview"]

    @MainActor
    static func run(
        _ app: XCUIApplication, _ screen: String, file: StaticString = #filePath, line: UInt = #line
    )
        throws
    {
        var issues: [String] = []
        try app.performAccessibilityAudit { issue in
            let id = issue.element?.identifier ?? ""
            let excused = content.contains(id)
            let text =
                "\(issue.compactDescription) | id=\(id) | label=\(issue.element?.label ?? "") | \(issue.detailedDescription)"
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
        let app = launch(["-scScreen", "record", "-scSyntheticCamera", "1"])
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

    @MainActor
    func testImportSheetAudit() throws {
        let app = launch(["-scScreen", "import"])
        XCTAssertTrue(app.buttons["import-choice-screen-recording"].waitForExistence(timeout: 60))
        try Audit.run(app, "Import")
    }

    @MainActor
    func testSettingsAudit() throws {
        let app = launch(["-scScreen", "settings"])
        XCTAssertTrue(
            app.descendants(matching: .any)["settings-cameras"].firstMatch.waitForExistence(timeout: 60))
        try Audit.run(app, "Settings")
    }

    @MainActor
    func testAddYourselfConfirmAudit() throws {
        let app = launch(["-scScreen", "add-yourself", "-scDemo", "1"])
        XCTAssertTrue(app.buttons["add-yourself-start"].waitForExistence(timeout: 120))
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
        for tool in ["speed", "text", "blur", "camera", "frame", "audio", "silences", "captions"] {
            tap("tool-\(tool)")
            let panel = tool == "speed" ? "clip" : tool
            XCTAssertTrue(
                app.descendants(matching: .any)["panel-\(panel)"].firstMatch.waitForExistence(timeout: 20),
                "panel-\(panel)")
            try Audit.run(app, "Panel \(panel)")
            if tool == "text" || tool == "blur" {
                let add = app.buttons["\(tool)-add"]
                if add.waitForExistence(timeout: 10) {
                    add.tap()
                    waitFor(tool == "text" ? "text" : "boxes") { $0 == "1" }
                    try Audit.run(app, "Panel \(panel) with an item")
                }
            }
            if app.buttons["panel-done"].exists { app.buttons["panel-done"].tap() }
            if tool == "speed" { selectClip(0) }
        }
    }
}
