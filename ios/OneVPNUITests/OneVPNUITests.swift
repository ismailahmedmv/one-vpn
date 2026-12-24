import XCTest

final class OneVPNUITests: XCTestCase {
    func testHomeShowsFourDetentMasterSwitch() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["stop_off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stop_dns"].exists)
        XCTAssertTrue(app.buttons["stop_speed"].exists)
        XCTAssertTrue(app.buttons["stop_mask"].exists)
    }
}
