import SwiftUI
import XCTest
@testable import OneVPN

@MainActor
private func freshDefaults(_ name: String = #function) -> UserDefaults {
    let suite = "onevpn-tests-\(name)-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@MainActor
final class AppSettingsTests: XCTestCase {
    func testDefaultsMatchZeroServerLightThemePlan() {
        let settings = AppSettings(defaults: freshDefaults())
        XCTAssertEqual(settings.theme, .system)
        XCTAssertNil(AppTheme.system.colorScheme)
        XCTAssertEqual(settings.tunnelMode, .fullTunnel)
        XCTAssertEqual(settings.routingProfile, .fullSpeed)
        XCTAssertFalse(settings.regionalDirectBypass)
        XCTAssertTrue(settings.lanBypass)
        XCTAssertTrue(settings.killSwitch)
        XCTAssertTrue(settings.postQuantum)
        XCTAssertFalse(settings.trafficPadding)
        XCTAssertFalse(settings.blockAds)
        XCTAssertFalse(settings.blockTrackers)
        XCTAssertEqual(settings.dnsProvider, .cloudflareMalware)
        XCTAssertTrue(settings.splitApps.isEmpty)
        XCTAssertTrue(settings.selectedAppIDs.isEmpty)
        XCTAssertTrue(settings.customRules.isEmpty)
        XCTAssertTrue(RoutingRules.isValidRule("example.com"))
        XCTAssertTrue(RoutingRules.isValidRule("192.168.1.0/24"))
        XCTAssertFalse(RoutingRules.isValidRule("bad domain!"))
        XCTAssertEqual(settings.anonymousID.split(separator: " ").count, 4)
    }

    func testThemeProfileAndSplitSettingsPersist() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.theme = .dark
        settings.routingProfile = .fullMask
        settings.splitMode = .include
        settings.toggleApp("youtube")
        settings.addCustomRule("WWW.Example.CN.")

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.routingProfile, .fullMask)
        XCTAssertEqual(reloaded.splitMode, .include)
        XCTAssertTrue(reloaded.isAppSelected("youtube"))
        XCTAssertTrue(reloaded.customRules.contains("example.cn"))
    }

    func testSplitSummaryUsesPlainLanguage() {
        let settings = AppSettings(defaults: freshDefaults())
        XCTAssertEqual(settings.splitSummary, "All apps protected")
        settings.toggleApp("youtube")
        XCTAssertEqual(settings.splitSummary, "1 app skips the VPN")
        settings.toggleApp("netflix")
        XCTAssertEqual(settings.splitSummary, "2 apps skip the VPN")

        settings.splitMode = .include
        XCTAssertEqual(settings.splitSummary, "No apps selected")
        settings.toggleApp("youtube")
        XCTAssertEqual(settings.splitSummary, "Only 1 app protected")
    }

    func testCustomProfileSecretsStoredOutsideUserDefaults() throws {
        let defaults = freshDefaults()
        let secrets = InMemoryProfileSecretStore()
        let settings = AppSettings(defaults: defaults, secretStore: secrets)
        let profile = try ProtocolParser.parse("hy2://super-secret-pass@hy.example:8443#Private-Hy2")
        settings.addProfile(profile)

        let storedJSON = String(data: try XCTUnwrap(defaults.data(forKey: "customProfiles")), encoding: .utf8) ?? ""
        XCTAssertFalse(storedJSON.contains("super-secret-pass"))
        XCTAssertEqual(settings.customProfiles.first?.rawConfig, "")
        XCTAssertEqual(settings.rawConfig(for: profile.id), "hy2://super-secret-pass@hy.example:8443#Private-Hy2")

        settings.removeProfile(profile)
        XCTAssertNil(settings.rawConfig(for: profile.id))
    }

    func testLegacyPlaintextProfilesMigrateToSecretStore() throws {
        let defaults = freshDefaults()
        let legacy = try ProtocolParser.parse("hy2://legacy-secret-token@hy.example:8443#Legacy")
        defaults.set(try JSONEncoder().encode([legacy]), forKey: "customProfiles")

        let secrets = InMemoryProfileSecretStore()
        let settings = AppSettings(defaults: defaults, secretStore: secrets)

        let storedJSON = String(data: try XCTUnwrap(defaults.data(forKey: "customProfiles")), encoding: .utf8) ?? ""
        XCTAssertFalse(storedJSON.contains("legacy-secret-token"))
        XCTAssertEqual(settings.customProfiles.first?.rawConfig, "")
        XCTAssertEqual(settings.rawConfig(for: legacy.id), legacy.rawConfig)
    }

    func testFirebaseAnonymousAuthStoresSecretsAndSignsOut() async throws {
        struct MockClient: FirebaseHTTPClient {
            func postJSON(url: URL, body: Data) async throws -> (Data, Int) {
                XCTAssertEqual(url.host, "identitytoolkit.googleapis.com")
                let json = #"{"localId":"anon-uid-123","refreshToken":"anon-refresh-456"}"#
                return (Data(json.utf8), 200)
            }
        }

        let secrets = InMemoryProfileSecretStore()
        let unconfigured = FirebaseAnonymousAuthService(secretStore: secrets, httpClient: MockClient(), apiKeyProvider: { nil })
        XCTAssertFalse(unconfigured.isConfigured)
        do {
            _ = try await unconfigured.signInAnonymously()
            XCTFail("Expected notConfigured error")
        } catch let error as FirebaseAnonymousAuthError {
            XCTAssertEqual(error, .notConfigured)
        }

        let service = FirebaseAnonymousAuthService(secretStore: secrets, httpClient: MockClient(), apiKeyProvider: { "test-api-key" })
        let session = try await service.signInAnonymously()
        XCTAssertEqual(session.uid, "anon-uid-123")
        XCTAssertEqual(session.refreshToken, "anon-refresh-456")
        XCTAssertEqual(service.currentSession, session)

        service.signOut()
        XCTAssertNil(service.currentSession)
    }

    func testNextDNSAndMullvadProviders() {
        XCTAssertEqual(DNSProvider.nextDNS.endpoint, "https://dns.nextdns.io")
        XCTAssertEqual(DNSProvider.mullvad.endpoint, "https://dns.mullvad.net/dns-query")
        XCTAssertTrue(DNSProvider.allCases.contains(.nextDNS))
        XCTAssertTrue(DNSProvider.allCases.contains(.mullvad))
    }
}

final class ProtocolParserTests: XCTestCase {
    func testParsesVlessReality() throws {
        let uri = "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&type=tcp#Tokyo-Reality"
        let parsed = try ProtocolParser.parse(uri)
        XCTAssertEqual(parsed.vpnProtocol, .vlessReality)
        XCTAssertEqual(parsed.host, "relay.example")
        XCTAssertEqual(parsed.port, 443)
        XCTAssertTrue(parsed.isFullMaskCapable)
        XCTAssertEqual(parsed.name, "Tokyo Reality")
    }

    func testRejectsRealityWithoutPublicKey() {
        let bad = "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=example.com"
        XCTAssertThrowsError(try ProtocolParser.parse(bad))
    }

    func testParsesHysteria2AndWireGuard() throws {
        let hy2 = try ProtocolParser.parse("hy2://secret@hy.example:8443?sni=hy.example#Edge-Hy2")
        XCTAssertEqual(hy2.vpnProtocol, .hysteria2)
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

    func testRejectsUnsafeOpenVPNDirectivesLoopbackAndInvalidPorts() {
        let unsafeOvpn = """
        client
        remote de100.example-vpn.net 1194
        script-security 2
        up /bin/sh -c id
        """
        XCTAssertThrowsError(try ProtocolParser.parse(unsafeOvpn))

        let loopbackVless = "vless://11111111-2222-3333-4444-555555555555@127.0.0.1:443?security=reality&sni=example.com&pbk=abc"
        XCTAssertThrowsError(try ProtocolParser.parse(loopbackVless))

        let badWgPort = """
        [Interface]
        PrivateKey = abc
        [Peer]
        PublicKey = def
        Endpoint = 198.51.100.10:notaport
        """
        XCTAssertThrowsError(try ProtocolParser.parse(badWgPort))

        let unsafeWgHook = """
        [Interface]
        PrivateKey = abc
        PostUp = /bin/sh -c id
        [Peer]
        PublicKey = def
        Endpoint = 198.51.100.10:51820
        """
        XCTAssertThrowsError(try ProtocolParser.parse(unsafeWgHook))

        let badOvpnPort = """
        client
        remote de100.example-vpn.net 99999
        """
        XCTAssertThrowsError(try ProtocolParser.parse(badOvpnPort))

        let linkLocalHy2 = "hy2://secret@169.254.169.254:443"
        XCTAssertThrowsError(try ProtocolParser.parse(linkLocalHy2))
    }
}

@MainActor
final class RoutingAndCatalogTests: XCTestCase {
    func testRegionalDirectAndPrivateIPv4() {
        let rules = RoutingRules()
        XCTAssertGreaterThanOrEqual(rules.regionalDirectDomains.count, 50)
        XCTAssertGreaterThanOrEqual(rules.adDomains.count, 70)
        XCTAssertGreaterThanOrEqual(rules.trackerDomains.count, 60)
        XCTAssertFalse(rules.shouldBlockDomain("ads.doubleclick.net", blockAds: false, blockTrackers: false))
        XCTAssertTrue(rules.shouldBlockDomain("ads.doubleclick.net", blockAds: true, blockTrackers: false))
        XCTAssertTrue(rules.shouldBlockDomain("www.google-analytics.com", blockAds: false, blockTrackers: true))
        XCTAssertFalse(rules.shouldBlockDomain("example.org", blockAds: true, blockTrackers: true))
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
        XCTAssertFalse(RoutingRules.isPrivateIPv4("1.1.1.1"))
    }

    func testZeroServerCatalogAndParityWithAndroid() throws {
        let catalog = ServerCatalog()
        XCTAssertGreaterThanOrEqual(catalog.servers.count, 4)
        let fullMaskOrder = VPNProtocol.failoverOrder(profile: .fullMask)
        XCTAssertEqual(fullMaskOrder.prefix(3), [.masque, .torWebTunnel, .torSnowflake])
        let fullSpeedOrder = VPNProtocol.failoverOrder(profile: .fullSpeed)
        XCTAssertEqual(fullSpeedOrder.prefix(2), [.masque, .wireGuard])

        let store = VPNStore(settings: AppSettings(defaults: freshDefaults()), catalog: catalog, routingRules: RoutingRules())
        XCTAssertEqual(store.currentStop, .off)
        store.settings.acceptedCloudflareTerms = CloudflareTerms.version
        store.selectMasterStop(.dnsOnly)
        XCTAssertEqual(store.settings.tunnelMode, .dnsOnly)
        store.selectMasterStop(.fullMask)
        XCTAssertEqual(store.settings.routingProfile, .fullMask)
        XCTAssertTrue(store.effectiveTrafficPadding)
        store.selectMasterStop(.fullSpeed)
        XCTAssertEqual(store.settings.routingProfile, .fullSpeed)
        XCTAssertFalse(store.effectiveTrafficPadding)
        store.selectMasterStop(.off)
        XCTAssertEqual(store.currentStop, .off)

        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let androidDomains = repo.appending(path: "android/app/src/main/assets/regional-direct-domains.txt")
        let iosDomains = try XCTUnwrap(Bundle.main.url(forResource: "regional-direct-domains", withExtension: "txt"))
        guard FileManager.default.fileExists(atPath: androidDomains.path) else {
            throw XCTSkip("Android assets folder not present.")
        }
        XCTAssertEqual(try String(contentsOf: iosDomains, encoding: .utf8), try String(contentsOf: androidDomains, encoding: .utf8))
    }

    func testServerListGroupsAndSearch() throws {
        let servers = ServerCatalog().servers
        XCTAssertEqual(
            Set(servers.filter(\.isBridge).map(\.id)),
            ["hybrid-warp-tor", "tor-webtunnel-cn", "tor-snowflake-cn"]
        )
        XCTAssertFalse(servers.filter(\.isCountry).isEmpty)
        XCTAssertTrue(servers.allSatisfy { !($0.isCountry && $0.isBridge) })

        let automatic = try XCTUnwrap(servers.first { $0.id == "auto-stealth-cn" })
        XCTAssertEqual(automatic.listName, "Automatic (recommended)")
        XCTAssertTrue(automatic.matches("recommended"))
        XCTAssertTrue(automatic.matches(""))
        XCTAssertFalse(automatic.matches("zzz"))
    }

    func testLastChosenStopIsKeptWhileOff() {
        let store = VPNStore(
            settings: AppSettings(defaults: freshDefaults()),
            catalog: ServerCatalog(),
            routingRules: RoutingRules()
        )
        store.settings.acceptedCloudflareTerms = CloudflareTerms.version
        for stop in [VPNStore.MasterStop.dnsOnly, .fullSpeed, .fullMask] {
            store.selectMasterStop(stop)
            store.selectMasterStop(.off)
            XCTAssertEqual(store.currentStop, .off)
            XCTAssertEqual(store.lastChosenStop, stop)
        }
    }

    func testCloudflareTermsAreAcceptedBeforeConnecting() async {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        let store = VPNStore(settings: settings, catalog: ServerCatalog(), routingRules: RoutingRules())
        store.selectMasterStop(.dnsOnly)
        // The simulator's stand-in connection starts on the next turn of the main actor.
        try? await Task.sleep(for: .milliseconds(50))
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

    func testLocalFallbackAdapterDoesNotBlackholeTraffic() throws {
        let adapter = LocalFallbackTunnelAdapter()
        XCTAssertFalse(adapter.forwardsPackets)
        XCTAssertFalse(adapter.isRunning)

        let config = TunnelCoreConfig.fromProviderConfiguration([:])
        XCTAssertEqual(config.tunnelMode, "full-tunnel")
        XCTAssertEqual(config.routingProfile, "full-speed")
        XCTAssertEqual(config.dnsServer, "1.1.1.2")
        XCTAssertFalse(config.multiHop)
        XCTAssertFalse(config.trafficPadding)
        XCTAssertFalse(config.useTor)

        let torMaskConfig = TunnelCoreConfig.fromProviderConfiguration([
            "tunnelMode": "full-tunnel",
            "routingProfile": "full-mask",
            "useTor": true,
            "exitCountry": ""
        ])
        XCTAssertTrue(torMaskConfig.useTor)
        XCTAssertEqual(torMaskConfig.exitCountry, "")

        let catalog = ServerCatalog()
        XCTAssertFalse(VPNStore.shouldUseTorEngine(selectedNode: catalog.route(withID: "auto-stealth-cn"), customProfile: nil, routingProfile: .fullSpeed))
        XCTAssertTrue(VPNStore.shouldUseTorEngine(selectedNode: catalog.route(withID: "auto-stealth-cn"), customProfile: nil, routingProfile: .fullMask))
        XCTAssertFalse(VPNStore.shouldUseTorEngine(selectedNode: catalog.route(withID: "cf-warp-masque"), customProfile: nil, routingProfile: .fullMask))
        XCTAssertTrue(VPNStore.shouldUseTorEngine(selectedNode: catalog.route(withID: "tor-webtunnel-cn"), customProfile: nil, routingProfile: .fullSpeed))
        XCTAssertTrue(VPNStore.shouldUseTorEngine(selectedNode: catalog.route(withID: "tor-exit-de"), customProfile: nil, routingProfile: .fullSpeed))

        try adapter.start(with: config)
        XCTAssertTrue(adapter.isRunning)
        adapter.stop()
        XCTAssertFalse(adapter.isRunning)
    }

    func testTunnelStatusSnapshotRoundTripAndRemoteLiteralResolution() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("onevpn-status-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let now = Date(timeIntervalSince1970: 1_766_600_000)
        let snapshot = TunnelStatusSnapshot(
            state: "connected",
            mode: "full-tunnel",
            profile: "full-mask",
            engine: "usque-masque",
            endpoint: "162.159.198.2",
            assignedIPv4: "172.16.0.2",
            lastError: nil,
            updatedAt: now
        )
        TunnelStatusStore.write(snapshot, to: tempURL)
        let loaded = try XCTUnwrap(TunnelStatusStore.read(from: tempURL))
        XCTAssertEqual(loaded, snapshot)

        XCTAssertEqual(resolveIPv4OrIPv6Literal("162.159.198.1"), "162.159.198.1")
        XCTAssertEqual(resolveIPv4OrIPv6Literal("2606:4700:103::1"), "2606:4700:103::1")
        XCTAssertEqual(resolveIPv4OrIPv6Literal("[2606:4700:103::1]"), "2606:4700:103::1")
        XCTAssertEqual(resolveIPv4OrIPv6Literal("   ", fallback: "162.159.198.2"), "162.159.198.2")
    }

    func testReconnectIfActiveNoOpsWhenDisconnectedAndReconnectsWhenActive() async {
        let store = VPNStore(
            settings: AppSettings(defaults: freshDefaults()),
            catalog: ServerCatalog(),
            routingRules: RoutingRules()
        )
        XCTAssertEqual(store.currentStop, .off)
        store.reconnectIfActive()
        XCTAssertEqual(store.currentStop, .off)

        store.selectMasterStop(.dnsOnly)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(store.isActive)
        store.settings.dnsProvider = .mullvad
        store.reconnectIfActive()
        try? await Task.sleep(for: .milliseconds(50))
        if case .connecting(_, _, let message) = store.state {
            XCTAssertTrue(message.contains("Mullvad"))
        } else if case .connected(_, let routeName, _, _) = store.state {
            XCTAssertTrue(routeName.contains("Mullvad"))
        } else {
            XCTFail("Expected connecting or connected state after reconnectIfActive(), got \(store.state)")
        }
        store.disconnect()
        XCTAssertEqual(store.currentStop, .off)
    }
}

@MainActor
final class CatsCradleLayoutTests: XCTestCase {
    func testTouchesPickTheNearestDotAndIgnoreEmptySpace() {
        for (compact, size) in [(false, CGSize(width: 340, height: 250)), (true, CGSize(width: 288, height: 172))] {
            let layout = CatsCradleLayout(size: size, compact: compact)
            for stop in VPNStore.MasterStop.allCases {
                let dot = layout.dot(for: stop)
                XCTAssertEqual(layout.stop(near: dot), stop)
                XCTAssertEqual(layout.stop(near: CGPoint(x: dot.x + 20, y: dot.y - 20)), stop)
                XCTAssertEqual(layout.wrappedDots(for: stop).count, stop.rawValue + 1)
            }
            XCTAssertNil(layout.stop(near: CGPoint(x: size.width / 2, y: size.height / 2)))
            XCTAssertNil(layout.stop(near: .zero))
        }
    }
}

final class ColorContrastTests: XCTestCase {
    /// 4.5:1 is what small text needs (WCAG AA).
    func testTextColorsCanBeRead() {
        for (scheme, background) in [(ColorScheme.light, UIColor(white: 0.95, alpha: 1)), (.dark, UIColor(white: 0.11, alpha: 1))] {
            for (name, color) in [("teal", OnePalette.teal(for: scheme)), ("danger", OnePalette.danger(for: scheme))] {
                XCTAssertGreaterThanOrEqual(contrast(UIColor(color), background), 4.5, "\(name) in \(scheme)")
            }
        }
    }

    private func contrast(_ first: UIColor, _ second: UIColor) -> CGFloat {
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ color: UIColor) -> CGFloat {
        var (r, g, b, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &alpha)
        let linear = [r, g, b].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
