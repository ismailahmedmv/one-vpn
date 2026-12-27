import XCTest

/// Opens every Mac screen, runs Apple's accessibility audit on it and takes a screenshot.
/// Debug builds only pretend to connect, so nothing here can reach Cloudflare.
final class MacScreenTests: XCTestCase {
    private var app: XCUIApplication!
    private var problems: [String] = []

    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        app?.terminate()
    }

    func testEveryScreenInLightAndDark() {
        for theme in ["light", "dark"] {
            launch(["-appTheme", theme, "-faceIDLock", "NO"])
            XCTAssertTrue(app.buttons["mac_stop_off"].waitForExistence(timeout: 15))
            check("\(theme)-home")
            for stop in ["dns", "speed", "mask", "off"] {
                app.buttons["mac_stop_\(stop)"].click()
                XCTAssertTrue(app.buttons["mac_stop_\(stop)"].wait(for: \.isSelected, toEqual: true, timeout: 5))
            }

            open("Servers")
            check("\(theme)-servers")
            app.buttons["Import config"].firstMatch.click()
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5))
            app.sheets.buttons["Paste text instead"].click()
            check("\(theme)-import")
            app.sheets.buttons["Cancel"].click()

            open("Apps & exceptions")
            check("\(theme)-apps")
            open("Settings")
            check("\(theme)-settings")
            app.terminate()
        }
        XCTAssertTrue(problems.isEmpty, "\n" + problems.joined(separator: "\n"))
    }

    func testAppLockHidesTheApp() {
        launch(["-faceIDLock", "YES"])
        XCTAssertTrue(app.staticTexts["One VPN Locked"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["mac_stop_speed"].exists)
        XCTAssertFalse(app.outlines.firstMatch.exists)
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + arguments
        app.launch()
    }

    private func open(_ section: String) {
        app.outlines.firstMatch.staticTexts[section].click()
        XCTAssertTrue(app.windows[section].waitForExistence(timeout: 5), "\(section) did not open")
    }

    private func check(_ name: String) {
        if let folder = ProcessInfo.processInfo.environment["SCREENSHOTS"] {
            let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try? app.windows.firstMatch.screenshot().pngRepresentation.write(to: file)
        }
        do {
            try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
                let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? "?"
                self.problems.append("\(name): \(issue.compactDescription) \(element)")
                return true
            }
        } catch {
            problems.append("\(name): \(error)")
        }
    }
}
