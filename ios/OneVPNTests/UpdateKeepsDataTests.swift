import XCTest
#if canImport(OneVPN)
@testable import OneVPN
#endif

/// Loads data exactly as released versions saved it and checks that this version
/// keeps all of it. Runs in both the iOS and the macOS test targets.
///
/// Keys and values are written out by hand on purpose: when a test here fails,
/// migrate the old data in `AppSettings`, never edit the fixture. After a release
/// that changes what is saved, add a fixture for that version.
@MainActor
final class UpdateKeepsDataTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() async throws {
        suites.forEach { UserDefaults().removePersistentDomain(forName: $0) }
    }

    /// Everything that 1.0.0 to 1.2.0 store alike, each set to a non-default value.
    private func commonDefaults() -> UserDefaults {
        let suite = "onevpn-update-tests-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let strings = [
            "appTheme": "dark",
            "tunnelMode": "dns-only",
            "routingProfile": "full-mask",
            "preferredProtocol": "wireguard",
            "dnsProvider": "quad9-doh",
            "selectedRouteId": "wg-1",
            "anonymousID": "1111 2222 3333 4444"
        ]
        let switches = [
            "multiHop": true,
            "regionalDirectBypass": true,
            "lanBypass": false,
            "trustedWifiPause": true,
            "tlsFragmentation": false,
            "autoHotSwap": false,
            "killSwitch": false,
            "postQuantum": false,
            "trafficPadding": true,
            "blockAds": true,
            "blockTrackers": true,
            "faceIDLock": true
        ]
        for (key, value) in strings { defaults.set(value, forKey: key) }
        for (key, value) in switches { defaults.set(value, forKey: key) }
        defaults.set(["example.org", "10.1.0.0/16"], forKey: "customRules")
        defaults.set(
            Data(#"""
            [{"id":"wg-1","name":"Home","host":"wg.example","port":51820,"vpnProtocol":"wireguard","isFullMaskCapable":false,"rawConfig":""},
             {"id":"hy-2","name":"Work","host":"hy.example","port":8443,"vpnProtocol":"hysteria2","isFullMaskCapable":true,"rawConfig":""}]
            """#.utf8),
            forKey: "customProfiles"
        )
        return defaults
    }

    private func assertKept(
        _ defaults: UserDefaults,
        splitMode: SplitTunnelMode,
        excluded: [SplitAppEntry],
        included: [SplitAppEntry],
        line: UInt = #line
    ) {
        let secrets = InMemoryProfileSecretStore()
        secrets.saveSecret("[Interface]\nPrivateKey = made-up", for: "wg-1")
        secrets.saveSecret("hy2://made-up@hy.example:8443#Work", for: "hy-2")

        // The second pass is the next launch after the update.
        for _ in 0..<2 {
            let settings = AppSettings(defaults: defaults, secretStore: secrets)
            XCTAssertEqual(settings.theme, .dark, line: line)
            XCTAssertEqual(settings.tunnelMode, .dnsOnly, line: line)
            XCTAssertEqual(settings.routingProfile, .fullMask, line: line)
            XCTAssertEqual(settings.preferredProtocol, .wireGuard, line: line)
            XCTAssertEqual(settings.dnsProvider, .quad9, line: line)
            XCTAssertEqual(settings.selectedRouteId, "wg-1", line: line)
            XCTAssertEqual(settings.anonymousID, "1111 2222 3333 4444", line: line)
            XCTAssertTrue(settings.multiHop, line: line)
            XCTAssertTrue(settings.regionalDirectBypass, line: line)
            XCTAssertFalse(settings.lanBypass, line: line)
            XCTAssertTrue(settings.trustedWifiPause, line: line)
            XCTAssertFalse(settings.tlsFragmentation, line: line)
            XCTAssertFalse(settings.autoHotSwap, line: line)
            XCTAssertFalse(settings.killSwitch, line: line)
            XCTAssertFalse(settings.postQuantum, line: line)
            XCTAssertTrue(settings.trafficPadding, line: line)
            XCTAssertTrue(settings.blockAds, line: line)
            XCTAssertTrue(settings.blockTrackers, line: line)
            XCTAssertTrue(settings.faceIDLock, line: line)
            XCTAssertEqual(settings.customRules, ["example.org", "10.1.0.0/16"], line: line)
            XCTAssertEqual(settings.customProfiles, [
                ImportedProfile(
                    id: "wg-1", name: "Home", host: "wg.example", port: 51820,
                    vpnProtocol: .wireGuard, isFullMaskCapable: false, rawConfig: ""
                ),
                ImportedProfile(
                    id: "hy-2", name: "Work", host: "hy.example", port: 8443,
                    vpnProtocol: .hysteria2, isFullMaskCapable: true, rawConfig: ""
                )
            ], line: line)
            XCTAssertEqual(settings.rawConfig(for: "wg-1"), "[Interface]\nPrivateKey = made-up", line: line)
            XCTAssertEqual(settings.rawConfig(for: "hy-2"), "hy2://made-up@hy.example:8443#Work", line: line)
            XCTAssertEqual(settings.splitMode, splitMode, line: line)
            XCTAssertEqual(settings.excludedSplitApps, excluded, line: line)
            XCTAssertEqual(settings.includedSplitApps, included, line: line)
        }
    }

    private let bankJSON = #"{"id":"com.example.bank","name":"Bank","kind":"macApp","path":"/Applications/Bank.app","domains":[]}"#
    private let siteJSON = #"{"id":"site","name":"My Site","kind":"custom","domains":["site.example"]}"#
    private let bank = SplitAppEntry(
        id: "com.example.bank", name: "Bank", kind: .macApp, path: "/Applications/Bank.app"
    )
    private let site = SplitAppEntry(id: "site", name: "My Site", kind: .custom, domains: ["site.example"])

    func testUpdateFrom120KeepsEverything() {
        let defaults = commonDefaults()
        defaults.set("include", forKey: "splitMode")
        defaults.set(Data("[\(bankJSON)]".utf8), forKey: "excludedSplitApps")
        defaults.set(Data("[\(siteJSON)]".utf8), forKey: "includedSplitApps")
        defaults.set(true, forKey: "hasSeenTrustCard")
        assertKept(defaults, splitMode: .include, excluded: [bank], included: [site])
        XCTAssertTrue(AppSettings(defaults: defaults, secretStore: InMemoryProfileSecretStore()).hasSeenTrustCard)
    }

    func testUpdateFrom109KeepsAppList() {
        let exceptions = commonDefaults()
        exceptions.set("exclude", forKey: "splitMode")
        exceptions.set(Data("[\(bankJSON),\(siteJSON)]".utf8), forKey: "splitApps")
        assertKept(exceptions, splitMode: .exclude, excluded: [bank, site], included: [])

        let onlyThese = commonDefaults()
        onlyThese.set("include", forKey: "splitMode")
        onlyThese.set(Data("[\(siteJSON)]".utf8), forKey: "splitApps")
        assertKept(onlyThese, splitMode: .include, excluded: [], included: [site])
    }

    func testUpdateFrom108KeepsAppList() throws {
        let defaults = commonDefaults()
        defaults.set("exclude", forKey: "splitMode")
        defaults.set(["telegram", "youtube"], forKey: "selectedAppIDs")
        let packs = try ["telegram", "youtube"].map { id in
            let pack = try XCTUnwrap(AppRulePacks.all.first { $0.id == id })
            return SplitAppEntry(id: id, name: pack.name, kind: .catalog, domains: pack.domains)
        }
        assertKept(defaults, splitMode: .exclude, excluded: packs, included: [])
    }

    func testOldAppListNeverReplacesOrReturnsAfterNewerChoices() {
        let newer = commonDefaults()
        newer.set(Data("[\(bankJSON)]".utf8), forKey: "splitApps")
        newer.set(Data("[\(siteJSON)]".utf8), forKey: "includedSplitApps")
        let kept = AppSettings(defaults: newer, secretStore: InMemoryProfileSecretStore())
        XCTAssertEqual(kept.excludedSplitApps, [])
        XCTAssertEqual(kept.includedSplitApps, [site])

        let cleared = commonDefaults()
        cleared.set(["youtube"], forKey: "selectedAppIDs")
        AppSettings(defaults: cleared, secretStore: InMemoryProfileSecretStore()).removeSplitApp(id: "youtube")
        let reloaded = AppSettings(defaults: cleared, secretStore: InMemoryProfileSecretStore())
        XCTAssertEqual(reloaded.excludedSplitApps, [])
    }
}
