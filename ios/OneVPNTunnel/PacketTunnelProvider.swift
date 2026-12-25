import Foundation
import NetworkExtension

/// Native NetworkExtension packet tunnel provider for One VPN.
///
/// The non-GPL engine bridge (`TunnelCoreAdapter`) drives prebuilt
/// `usque` (MIT), `Leaf` (Apache-2.0), `IPtProxy` (MIT), `Arti` (MIT/Apache-2.0),
/// `Xray-core` (MPL-2.0), `Hysteria 2` (MIT), or `wireguard-go` (MIT) frameworks
/// while staying well under iOS's 50 MB extension memory ceiling.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let coreAdapter: any TunnelCoreAdapter = LocalFallbackTunnelAdapter()

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let rawConfig = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
        let coreConfig = TunnelCoreConfig.fromProviderConfiguration(rawConfig)
        let tunnelMode = coreConfig.tunnelMode
        let dnsServer = coreConfig.dnsServer
        let bypassLAN = coreConfig.bypassLAN
        let remoteAddress = coreConfig.remoteAddress

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remoteAddress)
        settings.mtu = 1280

        let ipv4 = NEIPv4Settings(addresses: ["10.8.0.2"], subnetMasks: ["255.255.255.255"])
        let shouldRouteAllTraffic = (tunnelMode == "full-tunnel") && coreAdapter.forwardsPackets
        if shouldRouteAllTraffic {
            ipv4.includedRoutes = [NEIPv4Route.default()]
        }
        if bypassLAN && shouldRouteAllTraffic {
            ipv4.excludedRoutes = [
                NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
                NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
                NEIPv4Route(destinationAddress: "100.64.0.0", subnetMask: "255.192.0.0"),
                NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0")
            ]
        }
        settings.ipv4Settings = ipv4

        if shouldRouteAllTraffic {
            let ipv6 = NEIPv6Settings(addresses: ["fd00:1::2"], networkPrefixLengths: [128])
            ipv6.includedRoutes = [NEIPv6Route.default()]
            if bypassLAN {
                ipv6.excludedRoutes = [
                    NEIPv6Route(destinationAddress: "::1", networkPrefixLength: 128),
                    NEIPv6Route(destinationAddress: "fe80::", networkPrefixLength: 10),
                    NEIPv6Route(destinationAddress: "fc00::", networkPrefixLength: 7)
                ]
            }
            settings.ipv6Settings = ipv6
        }

        // Always configure encrypted DoH when no full-tunnel packet engine is attached
        // so normal traffic stays online while DNS queries are protected via OS DoH.
        let effectiveDns: String
        if !coreAdapter.forwardsPackets && (dnsServer == "system" || dnsServer.isEmpty) {
            effectiveDns = "https://security.cloudflare-dns.com/dns-query"
        } else {
            effectiveDns = dnsServer
        }

        if effectiveDns != "system" && !effectiveDns.isEmpty {
            let dnsSettings: NEDNSSettings
            if let dohURL = URL(string: effectiveDns), effectiveDns.hasPrefix("https://") {
                let bootstrapServers = Self.dohBootstrapServers(for: dohURL.host?.lowercased())
                let doh = NEDNSOverHTTPSSettings(servers: bootstrapServers)
                doh.serverURL = dohURL
                dnsSettings = doh
            } else {
                dnsSettings = NEDNSSettings(servers: [effectiveDns])
            }
            dnsSettings.matchDomains = [""]
            settings.dnsSettings = dnsSettings
        }

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                completionHandler(error)
                return
            }
            do {
                try self?.coreAdapter.start(with: coreConfig)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        coreAdapter.stop()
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
        case "dns.quad9.net":
            return ["9.9.9.9", "149.112.112.112"]
        case "dns.adguard-dns.com":
            return ["94.140.14.14", "94.140.15.15"]
        default:
            return []
        }
    }
}
