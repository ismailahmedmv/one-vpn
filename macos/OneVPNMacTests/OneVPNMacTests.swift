import XCTest

@MainActor
private func freshMacDefaults(_ name: String = #function) -> UserDefaults {
    let suite = "onevpn-mac-tests-\(name)-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@MainActor
final class OneVPNMacSettingsTests: XCTestCase {
    func testDefaultsMatchZeroServerLightThemePlan() {
        let settings = AppSettings(defaults: freshMacDefaults())
        XCTAssertEqual(settings.theme, .system)
        XCTAssertNil(AppTheme.system.colorScheme)
        XCTAssertEqual(settings.tunnelMode, .fullTunnel)
        XCTAssertEqual(settings.routingProfile, .fullSpeed)
        XCTAssertFalse(settings.regionalDirectBypass)
        XCTAssertTrue(settings.lanBypass)
        XCTAssertTrue(settings.killSwitch)
        XCTAssertTrue(settings.postQuantum)
        XCTAssertFalse(settings.trafficPadding)
        XCTAssertFalse(settings.multiHop)
        XCTAssertFalse(settings.blockAds)
        XCTAssertFalse(settings.blockTrackers)
        XCTAssertEqual(settings.dnsProvider, .cloudflareMalware)
        XCTAssertTrue(settings.splitApps.isEmpty)
        XCTAssertTrue(settings.selectedAppIDs.isEmpty)
        XCTAssertTrue(settings.customRules.isEmpty)
        XCTAssertEqual(settings.anonymousID.split(separator: " ").count, 4)
    }

    func testSettingsPersistenceAcrossReload() {
        let defaults = freshMacDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.theme = .dark
        settings.routingProfile = .fullMask
        settings.blockAds = true
        settings.blockTrackers = true
        settings.splitMode = .include
        settings.toggleApp("youtube")
        settings.addCustomRule("WWW.Example.CN.")

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.routingProfile, .fullMask)
        XCTAssertTrue(reloaded.blockAds)
        XCTAssertTrue(reloaded.blockTrackers)
        XCTAssertEqual(reloaded.splitMode, .include)
        XCTAssertTrue(reloaded.isAppSelected("youtube"))
        XCTAssertTrue(reloaded.customRules.contains("example.cn"))
    }

    func testCustomProfileSecretsStoredOutsideUserDefaultsAndMigrated() throws {
        let defaults = freshMacDefaults()
        let secrets = InMemoryProfileSecretStore()
        let settings = AppSettings(defaults: defaults, secretStore: secrets)
        let profile = try ProtocolParser.parse("hy2://mac-secret-token@hy.example:8443#Mac-Hy2")
        settings.addProfile(profile)

        let storedJSON = String(data: try XCTUnwrap(defaults.data(forKey: "customProfiles")), encoding: .utf8) ?? ""
        XCTAssertFalse(storedJSON.contains("mac-secret-token"))
        XCTAssertEqual(settings.customProfiles.first?.rawConfig, "")
        XCTAssertEqual(settings.rawConfig(for: profile.id), profile.rawConfig)

        settings.removeProfile(profile)
        XCTAssertNil(settings.rawConfig(for: profile.id))

        let legacyDefaults = freshMacDefaults("legacy")
        let legacy = try ProtocolParser.parse("hy2://legacy-mac-key@hy.example:8443#Legacy-Mac")
        legacyDefaults.set(try JSONEncoder().encode([legacy]), forKey: "customProfiles")
        let legacySecrets = InMemoryProfileSecretStore()
        let migrated = AppSettings(defaults: legacyDefaults, secretStore: legacySecrets)
        let migratedJSON = String(data: try XCTUnwrap(legacyDefaults.data(forKey: "customProfiles")), encoding: .utf8) ?? ""
        XCTAssertFalse(migratedJSON.contains("legacy-mac-key"))
        XCTAssertEqual(migrated.rawConfig(for: legacy.id), legacy.rawConfig)
    }

    func testFirebaseAnonymousAuthUsesSecretStore() async throws {
        struct MockClient: FirebaseHTTPClient {
            func postJSON(url: URL, body: Data) async throws -> (Data, Int) {
                let json = #"{"localId":"mac-anon-1","refreshToken":"mac-refresh-2"}"#
                return (Data(json.utf8), 200)
            }
        }
        let secrets = InMemoryProfileSecretStore()
        let service = FirebaseAnonymousAuthService(secretStore: secrets, httpClient: MockClient(), apiKeyProvider: { "test-key" })
        let session = try await service.signInAnonymously()
        XCTAssertEqual(session.uid, "mac-anon-1")
        XCTAssertEqual(service.currentSession, session)
        service.signOut()
        XCTAssertNil(service.currentSession)
    }
}

final class OneVPNMacProtocolParserTests: XCTestCase {
    func testParsesValidSupportedFormats() throws {
        let vless = try ProtocolParser.parse(
            "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&type=tcp#Tokyo-Reality"
        )
        XCTAssertEqual(vless.vpnProtocol, .vlessReality)
        XCTAssertEqual(vless.host, "relay.example")
        XCTAssertEqual(vless.port, 443)
        XCTAssertTrue(vless.isFullMaskCapable)
        XCTAssertEqual(vless.name, "Tokyo Reality")

        let hy2 = try ProtocolParser.parse("hy2://secret@hy.example:8443?sni=hy.example#Edge-Hy2")
        XCTAssertEqual(hy2.vpnProtocol, .hysteria2)
        XCTAssertEqual(hy2.port, 8443)
        XCTAssertTrue(hy2.isFullMaskCapable)

        let wg = """
        [Interface]
        PrivateKey = abc
        [Peer]
        PublicKey = def
        Endpoint = 198.51.100.10:51820
        """
        let parsedWG = try ProtocolParser.parse(wg)
        XCTAssertEqual(parsedWG.vpnProtocol, .wireGuard)
        XCTAssertEqual(parsedWG.host, "198.51.100.10")
        XCTAssertEqual(parsedWG.port, 51820)
        XCTAssertFalse(parsedWG.isFullMaskCapable)

        let ovpn = """
        client
        dev tun
        proto udp
        remote de100.example-vpn.net 1194
        """
        let parsedOVPN = try ProtocolParser.parse(ovpn)
        XCTAssertEqual(parsedOVPN.vpnProtocol, .openVPN)
        XCTAssertEqual(parsedOVPN.host, "de100.example-vpn.net")
        XCTAssertEqual(parsedOVPN.port, 1194)
        XCTAssertFalse(parsedOVPN.isFullMaskCapable)
    }

    func testRejectsUnsafeConfigsAndInvalidEndpoints() {
        let unsafeOvpn = """
        client
        remote de100.example-vpn.net 1194
        script-security 2
        up /bin/sh -c id
        """
        XCTAssertThrowsError(try ProtocolParser.parse(unsafeOvpn))

        let pluginOvpn = """
        client
        remote de100.example-vpn.net 1194
        plugin /tmp/evil.so
        """
        XCTAssertThrowsError(try ProtocolParser.parse(pluginOvpn))

        let badOvpnPort = """
        client
        remote de100.example-vpn.net notaport
        """
        XCTAssertThrowsError(try ProtocolParser.parse(badOvpnPort))

        let badWgPort = """
        [Interface]
        PrivateKey = abc
        [Peer]
        PublicKey = def
        Endpoint = 198.51.100.10:99999
        """
        XCTAssertThrowsError(try ProtocolParser.parse(badWgPort))

        let unsafeWgHook = """
        [Interface]
        PrivateKey = abc
        PreDown = /bin/sh -c id
        [Peer]
        PublicKey = def
        Endpoint = 198.51.100.10:51820
        """
        XCTAssertThrowsError(try ProtocolParser.parse(unsafeWgHook))

        XCTAssertThrowsError(
            try ProtocolParser.parse(
                "vless://11111111-2222-3333-4444-555555555555@127.0.0.1:443?security=reality&sni=example.com&pbk=abc"
            )
        )
        XCTAssertThrowsError(try ProtocolParser.parse("hy2://secret@localhost:443"))
        XCTAssertThrowsError(try ProtocolParser.parse("hy2://secret@169.254.169.254:443"))
        XCTAssertThrowsError(try ProtocolParser.parse("hy2://secret@[::1]:443"))
    }
}

@MainActor
final class OneVPNMacRoutingAndStoreTests: XCTestCase {
    private var testBundle: Bundle {
        Bundle(for: OneVPNMacRoutingAndStoreTests.self)
    }

    func testBundledRoutingListsAndFastSuffixLookup() {
        let rules = RoutingRules(bundle: testBundle)
        XCTAssertGreaterThanOrEqual(rules.regionalDirectDomains.count, 50)
        XCTAssertGreaterThanOrEqual(rules.adDomains.count, 70)
        XCTAssertGreaterThanOrEqual(rules.trackerDomains.count, 60)

        XCTAssertFalse(rules.shouldBlockDomain("ads.doubleclick.net", blockAds: false, blockTrackers: false))
        XCTAssertTrue(rules.shouldBlockDomain("ads.doubleclick.net", blockAds: true, blockTrackers: false))
        XCTAssertTrue(rules.shouldBlockDomain("www.google-analytics.com", blockAds: false, blockTrackers: true))
        XCTAssertFalse(rules.shouldBlockDomain("example.org", blockAds: true, blockTrackers: true))

        // Partial label boundary must NOT match
        XCTAssertFalse(rules.shouldBypass(host: "notalipay.com", profile: .fullMask))
        XCTAssertTrue(rules.shouldBypass(host: "pay.alipay.com", profile: .fullMask))
        XCTAssertTrue(rules.shouldBypass(host: "sub.example.cn", profile: .fullMask))
        XCTAssertFalse(rules.shouldBypass(host: "pay.alipay.com", profile: .fullSpeed))
        XCTAssertFalse(rules.shouldBypass(host: "google.com", profile: .fullMask))

        XCTAssertTrue(
            rules.shouldBypass(
                host: "www.youtube.com",
                profile: .fullMask,
                selectedAppIDs: ["youtube"],
                splitMode: .exclude
            )
        )
        XCTAssertFalse(
            rules.shouldBypass(
                host: "www.youtube.com",
                profile: .fullMask,
                selectedAppIDs: ["youtube"],
                splitMode: .include
            )
        )

        XCTAssertTrue(RoutingRules.isPrivateIPv4("192.168.1.1"))
        XCTAssertTrue(RoutingRules.isPrivateIPv4("10.0.0.5"))
        XCTAssertTrue(RoutingRules.isPrivateIPv4("100.64.0.1"))
        XCTAssertTrue(RoutingRules.isPrivateIPv4("169.254.1.2"))
        XCTAssertFalse(RoutingRules.isPrivateIPv4("1.1.1.1"))
    }

    func testCloudflareTermsAreAcceptedBeforeConnecting() {
        let defaults = freshMacDefaults()
        let settings = AppSettings(defaults: defaults)
        let store = VPNStore(
            settings: settings,
            catalog: ServerCatalog(bundle: testBundle),
            routingRules: RoutingRules(bundle: testBundle),
            useSystemTunnel: false
        )
        store.selectMasterStop(.dnsOnly)
        XCTAssertFalse(store.isAskingForCloudflareTerms)

        store.selectMasterStop(.fullSpeed)
        XCTAssertTrue(store.isAskingForCloudflareTerms)
        XCTAssertEqual(store.currentStop, .dnsOnly, "The current connection stays until the user accepts")

        store.declineCloudflareTerms()
        XCTAssertFalse(store.isAskingForCloudflareTerms)
        XCTAssertFalse(settings.hasAcceptedCloudflareTerms)
        XCTAssertEqual(store.currentStop, .dnsOnly)

        // Tor does not register with Cloudflare.
        store.selectMasterStop(.fullMask)
        XCTAssertFalse(store.isAskingForCloudflareTerms)
        XCTAssertEqual(settings.routingProfile, .fullMask)

        store.selectMasterStop(.fullSpeed)
        store.acceptCloudflareTerms()
        XCTAssertEqual(settings.routingProfile, .fullSpeed)
        XCTAssertFalse(store.isAskingForCloudflareTerms)
        XCTAssertTrue(AppSettings(defaults: defaults).hasAcceptedCloudflareTerms)

        settings.acceptedCloudflareTerms = "2000-01-01"
        store.selectMasterStop(.off)
        store.selectMasterStop(.fullSpeed)
        XCTAssertTrue(store.isAskingForCloudflareTerms, "Newer terms need a new answer")
        XCTAssertEqual(store.currentStop, .off)
        store.selectMasterStop(.off)
        XCTAssertFalse(store.isAskingForCloudflareTerms)
    }

    func testCatalogMasterSwitchAutoPaddingAndMultiHopGating() throws {
        let catalog = ServerCatalog(bundle: testBundle)
        XCTAssertGreaterThanOrEqual(catalog.servers.count, 5)
        XCTAssertNotNil(catalog.route(withID: "hybrid-warp-tor"))

        let settings = AppSettings(defaults: freshMacDefaults())
        let rules = RoutingRules(bundle: testBundle)
        let store = VPNStore(settings: settings, catalog: catalog, routingRules: rules, useSystemTunnel: false)

        XCTAssertEqual(store.currentStop, .off)
        XCTAssertFalse(store.effectiveTrafficPadding)
        XCTAssertFalse(store.effectiveMultiHop)

        settings.acceptedCloudflareTerms = CloudflareTerms.version
        settings.multiHop = true
        store.selectMasterStop(.dnsOnly)
        XCTAssertEqual(store.currentStop, .dnsOnly)
        XCTAssertFalse(store.effectiveTrafficPadding)
        XCTAssertFalse(store.effectiveMultiHop)

        store.selectMasterStop(.fullSpeed)
        XCTAssertEqual(store.currentStop, .fullSpeed)
        XCTAssertFalse(store.effectiveTrafficPadding)
        XCTAssertFalse(store.effectiveMultiHop)

        store.selectMasterStop(.fullMask)
        XCTAssertEqual(store.currentStop, .fullMask)
        XCTAssertTrue(store.effectiveTrafficPadding)
        XCTAssertTrue(store.effectiveMultiHop)

        store.selectMasterStop(.off)
        XCTAssertEqual(store.currentStop, .off)
        XCTAssertEqual(store.lastChosenStop, .fullMask)

        // Verify shared resource parity with iOS
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let iosDomains = repo.appending(path: "ios/OneVPN/Resources/regional-direct-domains.txt")
        let macDomains = try XCTUnwrap(testBundle.url(forResource: "regional-direct-domains", withExtension: "txt"))
        XCTAssertEqual(
            try String(contentsOf: macDomains, encoding: .utf8),
            try String(contentsOf: iosDomains, encoding: .utf8)
        )
    }
}
