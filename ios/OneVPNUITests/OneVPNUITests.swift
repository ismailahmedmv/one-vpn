import XCTest

final class OneVPNUITests: XCTestCase {
    func testHomeShowsDualDeckMasterSwitchAndModes() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["connectMasterControl"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mode_dnsOnly"].exists)
        XCTAssertTrue(app.buttons["mode_fullSpeed"].exists)
        XCTAssertTrue(app.buttons["mode_fullMask"].exists)
    }
}
