import XCTest

/// ADR-059: the Library's Exports button opens the kept exports.
final class ExportsUITests: XCTestCase {
    @MainActor
    func testExportsOpensFromTheLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-scFresh", "1"]
        app.launch()
        let button = app.buttons["library.exports"]
        XCTAssertTrue(button.waitForExistence(timeout: 60))
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["exports.empty"].waitForExistence(timeout: 10))
        try Audit.run(app, "Exports")
        app.buttons["exports.done"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 10))
    }
}
