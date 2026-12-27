import XCTest

/// Opens every screen, runs Apple's accessibility audit on it and takes a screenshot.
/// In the Simulator the app only pretends to connect, so nothing here can reach Cloudflare.
final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!
    private var problems: [String] = []

    override func setUp() {
        continueAfterFailure = true
    }

    func testEveryScreenInLightMode() {
        launch("light", ["-appTheme", "light"])
        checkEveryScreen()
        report()
    }

    func testEveryScreenInDarkModeWithTheLargestText() {
        launch("dark-large", [
            "-appTheme", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        checkEveryScreen()
        report()
    }

    func testRulesAndServersCanBeAddedAndRemoved() {
        launch("lists", ["-customRules", "()"])
        openTab("Apps")
        scrollTo(app.staticTexts["Advanced"]).tap()
        let field = scrollTo(app.textFields["Website or address, e.g. example.com"])
        field.tap()
        field.typeText("not a site\n")
        XCTAssertTrue(app.staticTexts["Enter a valid website or IP address, e.g. example.com."].waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "nas.example\n")
        let removeRule = app.buttons["Remove nas.example"]
        XCTAssertTrue(removeRule.waitForExistence(timeout: 5))
        scrollTo(removeRule).tap()
        XCTAssertTrue(removeRule.waitForNonExistence(timeout: 5))

        openTab("Servers")
        app.buttons["Import config"].tap()
        app.buttons["Paste text instead"].tap()
        let config = app.textViews["Server config"]
        XCTAssertTrue(config.waitForExistence(timeout: 5))
        config.tap()
        config.typeText("hy2://made-up@hy.example:8443#Test")
        app.buttons["Add"].tap()
        let removeServer = app.buttons["Remove Test"]
        XCTAssertTrue(removeServer.waitForExistence(timeout: 5))
        scrollTo(removeServer).tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(removeServer.waitForNonExistence(timeout: 5))
    }

    /// Needs Face ID turned on in the Simulator, as .github/workflows/ios.yml does.
    func testAppLockHidesTheApp() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FACE_ID_ENROLLED"] == "1")
        app = XCUIApplication()
        app.launchArguments = ["-faceIDLock", "YES", "-hasSeenTrustCard", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["One VPN Locked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["stop_speed"].exists)
        saveScreenshot("locked")
    }

    // MARK: - Helpers

    private var look = ""

    private func launch(_ look: String, _ arguments: [String]) {
        self.look = look
        app = XCUIApplication()
        app.launchArguments = ["-hasSeenTrustCard", "YES", "-faceIDLock", "NO"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["stop_off"].waitForExistence(timeout: 10))
    }

    private func checkEveryScreen() {
        checkWhileScrolling("home")
        scrollToTop()
        for stop in ["dns", "speed", "mask"] {
            app.buttons["stop_\(stop)"].tap()
            XCTAssertTrue(app.buttons["stop_\(stop)"].wait(for: \.isSelected, toEqual: true, timeout: 5))
            sleep(3)
            check("home-\(stop)")
        }
        app.buttons["stop_off"].tap()

        openTab("Servers")
        scrollTo(app.staticTexts["Trouble connecting?"]).tap()
        scrollTo(app.staticTexts["My own server"]).tap()
        scrollToTop()
        checkWhileScrolling("servers")
        app.buttons["Import config"].tap()
        app.buttons["Paste text instead"].tap()
        check("import")
        app.buttons["Cancel"].tap()

        openTab("Apps")
        scrollTo(app.staticTexts["Advanced"]).tap()
        scrollToTop()
        checkWhileScrolling("apps")
        scrollToTop()
        scrollTo(app.buttons["Add App or Service"]).tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        check("add-app")
        app.buttons["Done"].tap()

        openTab("Settings")
        scrollTo(app.staticTexts["Advanced settings"]).tap()
        scrollToTop()
        checkWhileScrolling("settings")
    }

    private func openTab(_ name: String) {
        app.tabBars.buttons[name].tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
    }

    private func checkWhileScrolling(_ name: String) {
        for page in 1...12 {
            check("\(name)-\(page)")
            let before = app.screenshot().pngRepresentation
            app.swipeUp(velocity: .slow)
            if app.screenshot().pngRepresentation == before { break }
        }
    }

    private func check(_ name: String) {
        let screen = "\(look)-\(name)"
        saveScreenshot(screen)
        // No contrast check: the app's gray is Apple's own, which gets darker with
        // Increase Contrast. The colors we chose are checked in OneVPNTests.
        var types: XCUIAccessibilityAuditType = .all
        types.remove(.contrast)
        do {
            try app.performAccessibilityAudit(for: types) { issue in
                let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? "?"
                self.problems.append("\(screen): \(issue.compactDescription) \(element)")
                return true
            }
        } catch {
            problems.append("\(screen): \(error)")
        }
    }

    private func report() {
        XCTAssertTrue(problems.isEmpty, "\n" + problems.joined(separator: "\n"))
    }

    private func saveScreenshot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @discardableResult
    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        for _ in 0..<15 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) should be on screen", file: file, line: line)
        return element
    }

    private func scrollToTop() {
        for _ in 0..<8 { app.swipeDown(velocity: .fast) }
    }
}

/// Runs after the other classes, because random taps change settings.
final class TapTests: XCTestCase {
    func testRandomTapsNeverBreakTheApp() {
        let seed = ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? UInt64.random(in: 1...999_999)
        print("Random taps: SEED=\(seed)")
        var random = SeededRandom(state: seed)
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenTrustCard", "YES", "-faceIDLock", "NO"]
        app.launch()

        for step in 1...150 {
            let start = app.coordinate(withNormalizedOffset: CGVector(
                dx: .random(in: 0.02...0.98, using: &random),
                dy: .random(in: 0.06...0.97, using: &random)
            ))
            if Int.random(in: 0..<6, using: &random) == 0 {
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: .random(in: 0.2...0.8, using: &random)))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else {
                start.tap()
            }
            guard app.state == .runningForeground else {
                return XCTFail("The app closed at step \(step). Repeat with SEED=\(seed)")
            }
        }
    }
}

private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    /// SplitMix64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
