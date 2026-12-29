import XCTest

final class OneVPNUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testHomeShowsFourDetentMasterSwitch() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["stop_off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stop_dns"].exists)
        XCTAssertTrue(app.buttons["stop_speed"].exists)
        XCTAssertTrue(app.buttons["stop_mask"].exists)
        XCTAssertTrue(app.otherElements["connectMasterControl"].exists)
    }

    func testNavigateTabsAndModes() {
        let app = launchApp()

        let stopOff = app.buttons["stop_off"]
        let stopDns = app.buttons["stop_dns"]
        let stopSpeed = app.buttons["stop_speed"]
        let stopMask = app.buttons["stop_mask"]
        XCTAssertTrue(stopOff.waitForExistence(timeout: 5))

        for stop in [stopDns, stopSpeed, stopMask, stopOff] {
            stop.tap()
            assertSelected(stop)
        }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

        tabBar.buttons["Servers"].tap()
        XCTAssertTrue(app.navigationBars["Servers"].waitForExistence(timeout: 5))

        tabBar.buttons["Apps"].tap()
        XCTAssertTrue(app.navigationBars["Apps & exceptions"].waitForExistence(timeout: 5))

        tabBar.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["System"].exists)
        XCTAssertTrue(app.buttons["Light"].exists)
        XCTAssertTrue(app.buttons["Dark"].exists)

        let verifyLabel = app.staticTexts["Check my connection"]
        XCTAssertFalse(verifyLabel.exists)
        let advanced = app.staticTexts["Advanced settings"]
        scrollTo(advanced, in: app)
        advanced.tap()
        scrollTo(verifyLabel, in: app)
    }

    func testDraggingTheBandPicksAMode() {
        let app = launchApp()
        let stopOff = app.buttons["stop_off"]
        let stopSpeed = app.buttons["stop_speed"]
        let stopMask = app.buttons["stop_mask"]
        XCTAssertTrue(stopOff.waitForExistence(timeout: 5))

        stopOff.press(forDuration: 0.1, thenDragTo: stopMask)
        assertSelected(stopMask)
        stopMask.press(forDuration: 0.1, thenDragTo: stopSpeed)
        assertSelected(stopSpeed)
        stopSpeed.press(forDuration: 0.1, thenDragTo: stopOff)
        assertSelected(stopOff)
    }

    func testFirstConnectionExplainsModesOnce() {
        let app = launchApp(seenIntro: false)
        let stopSpeed = app.buttons["stop_speed"]
        XCTAssertTrue(stopSpeed.waitForExistence(timeout: 5))

        stopSpeed.tap()
        let alert = app.alerts["Before you connect"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(stopSpeed.isSelected)
        alert.buttons["Continue"].tap()

        let agree = app.buttons["cloudflare_terms_agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 5))
        XCTAssertFalse(stopSpeed.isSelected)
        app.buttons["cloudflare_terms_decline"].tap()
        XCTAssertTrue(agree.waitForNonExistence(timeout: 5))
        XCTAssertFalse(stopSpeed.isSelected)

        stopSpeed.tap()
        XCTAssertTrue(agree.waitForExistence(timeout: 5))
        agree.tap()
        XCTAssertTrue(agree.waitForNonExistence(timeout: 5))
        assertSelected(stopSpeed)

        app.buttons["stop_mask"].tap()
        assertSelected(app.buttons["stop_mask"])
        XCTAssertFalse(alert.exists)
        app.buttons["stop_off"].tap()
    }

    func testChoosingACountryTurnsOnPrivateMode() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["stop_off"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Servers"].tap()
        let country = app.staticTexts["Germany"]
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        country.tap()

        assertSelected(app.buttons["stop_mask"])
        XCTAssertTrue(app.staticTexts["Protected · Germany"].waitForExistence(timeout: 10))

        app.buttons["stop_off"].tap()
        app.tabBars.buttons["Servers"].tap()
        app.staticTexts["Automatic (recommended)"].tap()
        XCTAssertTrue(app.staticTexts["Not protected"].waitForExistence(timeout: 5))
    }

    private func launchApp(seenIntro: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasSeenTrustCard", seenIntro ? "YES" : "NO",
            // Same date as CloudflareTerms.version.
            "-acceptedCloudflareTerms", seenIntro ? "2024-10-18" : "none"
        ]
        app.launch()
        return app
    }

    private func assertSelected(_ stop: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            stop.wait(for: \.isSelected, toEqual: true, timeout: 5),
            "\(stop) should be selected",
            file: file,
            line: line
        )
    }

    private func scrollTo(
        _ element: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for _ in 0..<5 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "\(element) should be on screen", file: file, line: line)
    }
}
