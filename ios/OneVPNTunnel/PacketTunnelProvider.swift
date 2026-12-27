import Foundation
import NetworkExtension
import os

private let tunnelLog = Logger(subsystem: "app.onevpn", category: "tunnel")

/// Native NetworkExtension packet tunnel provider for One VPN.
///
/// The non-GPL engine bridge (`TunnelCoreAdapter`) drives prebuilt
/// `usque` (MIT), `Leaf` (Apache-2.0), `IPtProxy` (MIT), `Arti` (MIT/Apache-2.0),
/// `Xray-core` (MPL-2.0), `Hysteria 2` (MIT), or `wireguard-go` (MIT) frameworks
/// while staying well under iOS's 50 MB extension memory ceiling.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var coreAdapter: any TunnelCoreAdapter = LocalFallbackTunnelAdapter()

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let rawConfig = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
        let coreConfig = TunnelCoreConfig.fromProviderConfiguration(rawConfig)
        let tunnelMode = coreConfig.tunnelMode
        let dnsServer = coreConfig.dnsServer
        let bypassLAN = coreConfig.bypassLAN

        TunnelStatusStore.write(
            TunnelStatusSnapshot(
                state: "starting",
                mode: tunnelMode,
                profile: coreConfig.routingProfile,
                engine: "starting",
                endpoint: coreConfig.remoteAddress,
                assignedIPv4: "",
                lastError: nil,
                updatedAt: Date()
            )
        )

        #if canImport(OneVPNCore)
        if tunnelMode == "full-tunnel" {
            if coreConfig.useTor || !coreConfig.exitCountry.isEmpty {
                startTorExitTunnel(coreConfig: coreConfig, dnsServer: dnsServer, bypassLAN: bypassLAN, completionHandler: completionHandler)
                return
            }
            if coreConfig.protocolName == "wireguard",
               let rawConf = coreConfig.rawCustomConfig,
               !rawConf.isEmpty {
                startWireGuardTunnel(coreConfig: coreConfig, rawConf: rawConf, dnsServer: dnsServer, bypassLAN: bypassLAN, completionHandler: completionHandler)
                return
            }
            if coreConfig.isCustomProfile || coreConfig.rawCustomConfig != nil {
                let err = NSError(
                    domain: "app.onevpn.tunnel",
                    code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported or incomplete custom profile configuration."]
                )
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: "custom",
                        endpoint: coreConfig.remoteAddress,
                        assignedIPv4: "",
                        lastError: err.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(err)
                return
            }
            startMasqueTunnel(coreConfig: coreConfig, dnsServer: dnsServer, bypassLAN: bypassLAN, completionHandler: completionHandler)
            return
        }
        #endif

        guard tunnelMode == "dns-only" else {
            let err = NSError(
                domain: "app.onevpn.tunnel",
                code: 9,
                userInfo: [NSLocalizedDescriptionKey: "Full-tunnel engine missing from this build."]
            )
            TunnelStatusStore.write(
                TunnelStatusSnapshot(
                    state: "error",
                    mode: coreConfig.tunnelMode,
                    profile: coreConfig.routingProfile,
                    engine: "unavailable",
                    endpoint: coreConfig.remoteAddress,
                    assignedIPv4: "",
                    lastError: err.localizedDescription,
                    updatedAt: Date()
                )
            )
            completionHandler(err)
            return
        }

        applyNetworkSettingsAndStart(
            coreConfig: coreConfig,
            adapter: LocalFallbackTunnelAdapter(),
            tunnelRemoteAddress: coreConfig.remoteAddress,
            assignedIPv4: "10.8.0.2",
            assignedIPv6: nil,
            dnsServer: dnsServer,
            bypassLAN: bypassLAN,
            routeAllTraffic: false,
            completionHandler: completionHandler
        )
    }

    #if canImport(OneVPNCore)
    private func startTorExitTunnel(
        coreConfig: TunnelCoreConfig,
        dnsServer: String,
        bypassLAN: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        #if canImport(OneVPNTor)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let adapter = TorSocksTunnelAdapter(packetFlow: self.packetFlow)
            do {
                let port = try adapter.bootstrap(exitCountry: coreConfig.exitCountry)
                let exitLabel = coreConfig.exitCountry.isEmpty ? "global" : coreConfig.exitCountry
                tunnelLog.info("Arti Tor bootstrapped on 127.0.0.1:\(port) (exit=\(exitLabel, privacy: .public))")
                // Use non-loopback documentation IPv4 as tunnelRemoteAddress so iOS
                // never overwrites loopback 127.0.0.1 routing needed by Go->Rust SOCKS5.
                self.applyNetworkSettingsAndStart(
                    coreConfig: coreConfig,
                    adapter: adapter,
                    tunnelRemoteAddress: "198.51.100.1",
                    assignedIPv4: "10.8.0.2",
                    assignedIPv6: "fd00:1::2",
                    dnsServer: "1.1.1.1",
                    bypassLAN: bypassLAN,
                    routeAllTraffic: true,
                    completionHandler: completionHandler
                )
            } catch {
                adapter.stop()
                tunnelLog.error("Tor bootstrap failed: \(error.localizedDescription, privacy: .public)")
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: "arti-tor",
                        endpoint: coreConfig.exitCountry.isEmpty ? "global" : coreConfig.exitCountry,
                        assignedIPv4: "",
                        lastError: error.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(error)
            }
        }
        #else
        let err = NSError(
            domain: "app.onevpn.tunnel",
            code: 8,
            userInfo: [NSLocalizedDescriptionKey: "Tor exit-country (\(coreConfig.exitCountry)) requires the OneVPNTor engine slice in this build."]
        )
        tunnelLog.error("Tor exit unavailable: \(err.localizedDescription, privacy: .public)")
        TunnelStatusStore.write(
            TunnelStatusSnapshot(
                state: "error",
                mode: coreConfig.tunnelMode,
                profile: coreConfig.routingProfile,
                engine: "arti-tor",
                endpoint: coreConfig.exitCountry,
                assignedIPv4: "",
                lastError: err.localizedDescription,
                updatedAt: Date()
            )
        )
        completionHandler(err)
        #endif
    }

    private func startWireGuardTunnel(
        coreConfig: TunnelCoreConfig,
        rawConf: String,
        dnsServer: String,
        bypassLAN: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let info = try WireGuardTunnelAdapter.parseConfig(rawConf)
                let adapter = WireGuardTunnelAdapter(rawConfig: rawConf, packetFlow: self.packetFlow)
                let remote = info.endpointHost.isEmpty ? coreConfig.remoteAddress : info.endpointHost
                let effectiveDns = info.dns.isEmpty ? dnsServer : info.dns
                self.applyNetworkSettingsAndStart(
                    coreConfig: coreConfig,
                    adapter: adapter,
                    tunnelRemoteAddress: remote,
                    assignedIPv4: info.ipv4,
                    assignedIPv6: info.ipv6.isEmpty ? nil : info.ipv6,
                    dnsServer: effectiveDns,
                    bypassLAN: bypassLAN,
                    routeAllTraffic: true,
                    completionHandler: completionHandler
                )
            } catch {
                tunnelLog.error("WireGuard startup failed: \(error.localizedDescription, privacy: .public)")
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: "wireguard-go",
                        endpoint: coreConfig.remoteAddress,
                        assignedIPv4: "",
                        lastError: error.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(error)
            }
        }
    }

    private func startMasqueTunnel(
        coreConfig: TunnelCoreConfig,
        dnsServer: String,
        bypassLAN: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
                let configPath = appSupport.appendingPathComponent("usque-config.json").path
                let info = try UsqueMasqueTunnelAdapter.ensureRegistered(
                    configPath: configPath,
                    termsAccepted: coreConfig.cloudflareTermsAccepted
                )
                tunnelLog.info("WARP registered; starting MASQUE (profile=\(coreConfig.routingProfile, privacy: .public))")
                let adapter = UsqueMasqueTunnelAdapter(configPath: configPath, packetFlow: self.packetFlow)
                let remote = (coreConfig.routingProfile == "full-mask" && !info.endpointH2V4.isEmpty)
                    ? info.endpointH2V4
                    : (info.endpointV4.isEmpty ? coreConfig.remoteAddress : info.endpointV4)
                let v4 = info.ipv4.split(separator: "/").first.map(String.init) ?? "172.16.0.2"
                let v6 = info.ipv6.split(separator: "/").first.map(String.init)

                self.applyNetworkSettingsAndStart(
                    coreConfig: coreConfig,
                    adapter: adapter,
                    tunnelRemoteAddress: remote,
                    assignedIPv4: v4,
                    assignedIPv6: v6,
                    dnsServer: dnsServer,
                    bypassLAN: bypassLAN,
                    routeAllTraffic: true,
                    completionHandler: completionHandler
                )
            } catch {
                tunnelLog.error("MASQUE startup failed: \(error.localizedDescription, privacy: .public)")
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: "usque-masque",
                        endpoint: coreConfig.remoteAddress,
                        assignedIPv4: "",
                        lastError: error.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(error)
            }
        }
    }
    #endif

    private func applyNetworkSettingsAndStart(
        coreConfig: TunnelCoreConfig,
        adapter: any TunnelCoreAdapter,
        tunnelRemoteAddress: String,
        assignedIPv4: String,
        assignedIPv6: String?,
        dnsServer: String,
        bypassLAN: Bool,
        routeAllTraffic: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        coreAdapter = adapter
        let resolvedRemote = resolveIPv4OrIPv6Literal(tunnelRemoteAddress)
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: resolvedRemote)
        settings.mtu = 1280

        let ipv4 = NEIPv4Settings(addresses: [assignedIPv4], subnetMasks: ["255.255.255.255"])
        let shouldRouteAllTraffic = routeAllTraffic && adapter.forwardsPackets
        if shouldRouteAllTraffic {
            ipv4.includedRoutes = [NEIPv4Route.default()]
        }
        if bypassLAN && shouldRouteAllTraffic {
            var excluded: [NEIPv4Route] = [
                NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
                NEIPv4Route(destinationAddress: "100.64.0.0", subnetMask: "255.192.0.0"),
                NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0")
            ]
            if !assignedIPv4.hasPrefix("172.") {
                excluded.append(NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"))
            }
            ipv4.excludedRoutes = excluded
        }
        if shouldRouteAllTraffic {
            if coreConfig.splitMode == "exclude" {
                var excludedV4 = ipv4.excludedRoutes ?? []
                for rule in coreConfig.customRules {
                    if let cidr = Self.parseIPv4CIDR(rule) {
                        excludedV4.append(NEIPv4Route(destinationAddress: cidr.address, subnetMask: cidr.subnetMask))
                    }
                }
                if !excludedV4.isEmpty {
                    ipv4.excludedRoutes = excludedV4
                }
            }
        }
        settings.ipv4Settings = ipv4

        if shouldRouteAllTraffic {
            let v6Addr = (assignedIPv6?.isEmpty == false) ? assignedIPv6! : "fd00:1::2"
            let ipv6 = NEIPv6Settings(addresses: [v6Addr], networkPrefixLengths: [128])
            ipv6.includedRoutes = [NEIPv6Route.default()]
            var excludedV6: [NEIPv6Route] = bypassLAN
                ? [NEIPv6Route(destinationAddress: "fc00::", networkPrefixLength: 7)]
                : []
            if coreConfig.splitMode == "exclude" {
                for rule in coreConfig.customRules {
                    if let cidr = Self.parseIPv6CIDR(rule) {
                        excludedV6.append(NEIPv6Route(destinationAddress: cidr.address, networkPrefixLength: NSNumber(value: cidr.prefixLength)))
                    }
                }
            }
            if !excludedV6.isEmpty {
                ipv6.excludedRoutes = excludedV6
            }
            settings.ipv6Settings = ipv6
        }

        // Always configure encrypted DoH when no full-tunnel packet engine is attached
        // so normal traffic stays online while DNS queries are protected via OS DoH.
        let effectiveDns: String
        if dnsServer == "system" || dnsServer.isEmpty {
            effectiveDns = "https://security.cloudflare-dns.com/dns-query"
        } else {
            effectiveDns = dnsServer
        }

        if effectiveDns != "system" && !effectiveDns.isEmpty {
            let dnsSettings: NEDNSSettings
            if let dohURL = URL(string: effectiveDns), effectiveDns.hasPrefix("https://") {
                let bootstrapServers = Self.dohBootstrapServers(for: dohURL.host?.lowercased())
                // Inside full-tunnel mode with DNS ad/tracker blocking active, send UDP/53
                // inside the encrypted tunnel so Go's filteringTunnelDevice can return NXDOMAIN.
                if shouldRouteAllTraffic && (coreConfig.blockAds || coreConfig.blockTrackers) && !bootstrapServers.isEmpty {
                    dnsSettings = NEDNSSettings(servers: bootstrapServers)
                } else {
                    let doh = NEDNSOverHTTPSSettings(servers: bootstrapServers)
                    doh.serverURL = dohURL
                    dnsSettings = doh
                }
            } else {
                let dnsServers = effectiveDns
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").first.map(String.init) ?? "" }
                    .filter { !$0.isEmpty }
                dnsSettings = NEDNSSettings(servers: dnsServers.isEmpty ? [effectiveDns] : dnsServers)
            }
            dnsSettings.matchDomains = [""]
            settings.dnsSettings = dnsSettings
        }

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                self?.coreAdapter.stop()
                tunnelLog.error("setTunnelNetworkSettings failed: \(error.localizedDescription, privacy: .public)")
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: adapter.engineName,
                        endpoint: resolvedRemote,
                        assignedIPv4: assignedIPv4,
                        lastError: error.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(error)
                return
            }
            do {
                try self?.coreAdapter.start(with: coreConfig)
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "connected",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: adapter.engineName,
                        endpoint: resolvedRemote,
                        assignedIPv4: assignedIPv4,
                        lastError: nil,
                        updatedAt: Date()
                    )
                )
                completionHandler(nil)
            } catch {
                self?.coreAdapter.stop()
                tunnelLog.error("\(adapter.engineName, privacy: .public) adapter start failed: \(error.localizedDescription, privacy: .public)")
                TunnelStatusStore.write(
                    TunnelStatusSnapshot(
                        state: "error",
                        mode: coreConfig.tunnelMode,
                        profile: coreConfig.routingProfile,
                        engine: adapter.engineName,
                        endpoint: resolvedRemote,
                        assignedIPv4: assignedIPv4,
                        lastError: error.localizedDescription,
                        updatedAt: Date()
                    )
                )
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        coreAdapter.stop()
        let existing = TunnelStatusStore.read()
        let preserveError = (reason != .userInitiated && reason != .none && reason != .superceded)
            ? existing?.lastError
            : nil
        TunnelStatusStore.write(
            TunnelStatusSnapshot(
                state: "stopped",
                mode: existing?.mode ?? "",
                profile: existing?.profile ?? "",
                engine: coreAdapter.engineName,
                endpoint: existing?.endpoint ?? "",
                assignedIPv4: existing?.assignedIPv4 ?? "",
                lastError: preserveError,
                updatedAt: Date()
            )
        )
        completionHandler()
    }

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        let status = coreAdapter.isRunning ? "running" : "stopped"
        completionHandler?(Data(status.utf8))
    }

    private static func dohBootstrapServers(for host: String?) -> [String] {
        switch host {
        case "cloudflare-dns.com":
            return ["1.1.1.1", "1.0.0.1"]
        case "security.cloudflare-dns.com":
            return ["1.1.1.2", "1.0.0.2"]
        case "family.cloudflare-dns.com":
            return ["1.1.1.3", "1.0.0.3"]
        case "dns.nextdns.io":
            return ["45.90.28.0", "45.90.30.0"]
        case "dns.mullvad.net":
            return ["194.242.2.2", "194.242.2.3"]
        case "dns.quad9.net":
            return ["9.9.9.9", "149.112.112.112"]
        case "dns.adguard-dns.com":
            return ["94.140.14.14", "94.140.15.15"]
        default:
            return []
        }
    }

    private static func parseIPv4CIDR(_ raw: String) -> (address: String, subnetMask: String)? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]), (0...32).contains(prefix) else { return nil }
        let ip = String(parts[0])
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return nil }
        let maskInt: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - prefix))
        let mask = "\((maskInt >> 24) & 0xFF).\((maskInt >> 16) & 0xFF).\((maskInt >> 8) & 0xFF).\(maskInt & 0xFF)"
        return (ip, mask)
    }

    private static func parseIPv6CIDR(_ raw: String) -> (address: String, prefixLength: Int)? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]), (0...128).contains(prefix) else { return nil }
        let ip = String(parts[0])
        var addr = in6_addr()
        guard inet_pton(AF_INET6, ip, &addr) == 1 else { return nil }
        return (ip, prefix)
    }
}
