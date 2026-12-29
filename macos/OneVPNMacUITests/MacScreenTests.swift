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
            launch(["-appTheme", theme, "-faceIDLock", "NO", "-acceptedCloudflareTerms", "none"])
            XCTAssertTrue(app.buttons["mac_stop_off"].waitForExistence(timeout: 15))
            check("\(theme)-home")
            for stop in ["dns", "speed", "mask", "off"] {
                app.buttons["mac_stop_\(stop)"].click()
                if stop == "speed" {
                    // The first mode that uses Cloudflare's network.
                    let agree = app.buttons["cloudflare_terms_agree"].firstMatch
                    XCTAssertTrue(agree.waitForExistence(timeout: 10))
                    check("\(theme)-terms")
                    agree.click()
                }
                XCTAssertTrue(app.buttons["mac_stop_\(stop)"].wait(for: \.isSelected, toEqual: true, timeout: 5))
            }

            open("Servers")
            check("\(theme)-servers")
            // The list's own name must not replace the names of the rows in it.
            let named = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Servers"))
            XCTAssertLessThan(named.count, 10)
            app.buttons["Import config"].firstMatch.click()
            // Found by name anywhere, because macOS doesn't always report the sheet around it.
            let paste = app.descendants(matching: .any)["Paste text instead"].firstMatch
            guard paste.waitForExistence(timeout: 10) else {
                saveScreenshot("\(theme)-import-missing")
                return XCTFail("The import sheet did not open:\n\(app.debugDescription)\n" + problems.joined(separator: "\n"))
            }
            paste.click()
            check("\(theme)-import")
            app.buttons["Cancel"].firstMatch.click()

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

    private func saveScreenshot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try? app.windows.firstMatch.screenshot().pngRepresentation.write(to: file)
    }

    private func check(_ name: String) {
        saveScreenshot(name)
        do {
            let window = app.windows.firstMatch.frame
            try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
                if let found = issue.element,
                   found.elementType == .group || found.frame.maxY <= window.minY {
                    // Boxes that only hold other things, which are checked themselves, and
                    // the system's menu bar above the window. macOS gives neither a name.
                    return true
                }
                let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? "?"
                let problem = "\(name): \(issue.compactDescription) \(element)"
                print("Accessibility problem: \(problem)") // kept even if a later step stops the test
                self.problems.append(problem)
                return true
            }
        } catch {
            problems.append("\(name): \(error)")
        }
    }
}
