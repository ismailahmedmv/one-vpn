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

    func testNavigateTabsAndModes() {
        let app = XCUIApplication()
        app.launch()

        let stopOff = app.buttons["stop_off"]
        let stopDns = app.buttons["stop_dns"]
        let stopSpeed = app.buttons["stop_speed"]
        let stopMask = app.buttons["stop_mask"]
        XCTAssertTrue(stopOff.waitForExistence(timeout: 5))

        stopDns.tap()
        XCTAssertTrue(stopDns.exists)
        stopSpeed.tap()
        XCTAssertTrue(stopSpeed.exists)
        stopMask.tap()
        XCTAssertTrue(stopMask.exists)
        stopOff.tap()
        XCTAssertTrue(stopOff.exists)

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

        tabBar.buttons["Servers"].tap()
        XCTAssertTrue(app.navigationBars["Servers"].waitForExistence(timeout: 5))

        tabBar.buttons["Split"].tap()
        XCTAssertTrue(app.navigationBars["Split Tunneling"].waitForExistence(timeout: 5))

        tabBar.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["System"].exists)
        XCTAssertTrue(app.buttons["Light"].exists)
        XCTAssertTrue(app.buttons["Dark"].exists)

        let verifyLabel = app.staticTexts["Verify Connection"]
        if !verifyLabel.exists {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(verifyLabel.waitForExistence(timeout: 5))
    }
}
