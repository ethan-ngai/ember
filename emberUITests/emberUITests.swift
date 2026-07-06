import XCTest

/// Launch smoke test for the menu bar app.
final class emberUITests: XCTestCase {
    @MainActor
    func testAppLaunchesWithoutCrashing() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.state == .runningForeground || app.state == .runningBackground)
    }
}
