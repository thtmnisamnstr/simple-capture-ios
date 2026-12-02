import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testShowsEngineVersion() throws {
        let app = XCUIApplication()
        app.launch()
        let label = app.staticTexts["engine-version"]
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        XCTAssertTrue(label.label.hasPrefix("sc-mobile "))
    }
}
