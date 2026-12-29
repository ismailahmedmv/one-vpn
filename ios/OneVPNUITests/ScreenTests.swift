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
        XCTAssertFalse(app.descendants(matching: .any)["Servers"].exists)
        XCTAssertFalse(app.buttons["stop_speed"].exists)
        saveScreenshot("locked")
    }

    // MARK: - Helpers

    private static let tabs = ["Home", "Servers", "Apps", "Settings"]
    private var look = ""

    private func launch(_ look: String, _ arguments: [String]) {
        self.look = look
        app = XCUIApplication()
        app.launchArguments = ["-hasSeenTrustCard", "YES", "-faceIDLock", "NO", "-acceptedCloudflareTerms", "none"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["stop_off"].waitForExistence(timeout: 10))
    }

    private func checkEveryScreen() {
        checkWhileScrolling("home")
        scrollToTop()
        for stop in ["dns", "speed", "mask"] {
            app.buttons["stop_\(stop)"].tap()
            if stop == "speed" {
                // The first mode that uses Cloudflare's network.
                let agree = app.buttons["cloudflare_terms_agree"]
                XCTAssertTrue(agree.waitForExistence(timeout: 10))
                sleep(1)
                check("terms")
                scrollTo(agree).tap()
                XCTAssertTrue(agree.waitForNonExistence(timeout: 10))
            }
            XCTAssertTrue(app.buttons["stop_\(stop)"].wait(for: \.isSelected, toEqual: true, timeout: 20))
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
        app.tab(name).tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
    }

    private func checkWhileScrolling(_ name: String) {
        for page in 1...12 {
            check("\(name)-\(page)")
            let before = textPositions()
            app.swipeUp(velocity: .slow)
            if textPositions() == before { break }
        }
    }

    /// Stays the same at the end of a page, even while something on it is animating.
    private func textPositions() -> [String] {
        func list(_ element: XCUIElementSnapshot) -> [String] {
            let isText = element.elementType == .staticText || element.elementType == .button
            return (isText ? ["\(element.label) \(element.frame)"] : []) + element.children.flatMap { list($0) }
        }
        guard let screen = try? app.snapshot() else {
            XCTFail("Could not read the screen")
            return []
        }
        return list(screen)
    }

    private func check(_ name: String) {
        let screen = "\(look)-\(name)"
        saveScreenshot(screen)
        recordTextHeights()
        // No contrast check: the app's gray is Apple's own, which gets darker with
        // Increase Contrast. The colors we chose are checked in OneVPNTests.
        // No text size or cut-off checks: they change the text size while lists are on screen,
        // and then report lines that do grow and fit. checkTextGrew() measures growth instead.
        let kinds: [XCUIAccessibilityAuditType] = [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
        do {
            try audit(XCUIAccessibilityAuditType(kinds), on: screen)
        } catch {
            // Usually out of time, so check one kind at a time.
            print("\(screen): \(error)")
            for kind in kinds {
                do { try audit(kind, on: screen) } catch { problems.append("\(screen): \(kind) \(error)") }
            }
        }
    }

    private func audit(_ kinds: XCUIAccessibilityAuditType, on screen: String) throws {
        try app.performAccessibilityAudit(for: kinds) { issue in
            let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? "?"
            let problem = "\(screen): \(issue.compactDescription) \(element) \(issue.detailedDescription)"
            print("Accessibility problem: \(problem)") // kept even if a later step stops the test
            self.problems.append(problem)
            return true
        }
    }

    /// Tallest height of each text, for each look.
    nonisolated(unsafe) private static var textHeights: [String: [String: CGFloat]] = [:]

    private func recordTextHeights() {
        func record(_ element: XCUIElementSnapshot) {
            // Apple keeps bar text small, and our mode names stop growing so they don't cover each other.
            if element.elementType == .navigationBar || element.elementType == .tabBar { return }
            if element.identifier.hasPrefix("stop_") || Self.tabs.contains(element.label) { return }
            if element.elementType == .staticText {
                let tallest = Self.textHeights[look]?[element.label] ?? 0
                Self.textHeights[look, default: [:]][element.label] = max(tallest, element.frame.height)
            }
            element.children.forEach { record($0) }
        }
        if let screen = try? app.snapshot() { record(screen) }
    }

    /// Runs after both looks, in whichever test comes second.
    private func checkTextGrew() {
        guard let normal = Self.textHeights["light"], let large = Self.textHeights["dark-large"] else { return }
        let shared = normal.filter { large[$0.key] != nil }
        XCTAssertGreaterThan(shared.count, 20, "Too few texts to compare")
        for (text, height) in shared where large[text]! < height * 1.2 {
            problems.append("\"\(text)\" does not grow with the text size: \(height) then \(large[text]!)")
        }
    }

    private func report() {
        checkTextGrew()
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
        // Accepted (the date is CloudflareTerms.version), because the terms have links that leave the app.
        app.launchArguments = ["-hasSeenTrustCard", "YES", "-faceIDLock", "NO", "-acceptedCloudflareTerms", "2024-10-18"]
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
