import XCTest

final class FlowTests: XCTestCase {
    @MainActor func testLaunch() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["solidMailer"].waitForExistence(timeout: 10))
    }
}
