import Foundation
import NetworkExtension

/// Native NetworkExtension packet tunnel provider for One VPN.
///
/// The non-GPL engine bridge (`TunnelCoreAdapter`) is isolated below so the
/// future prebuilt `Arti` (MIT/Apache-2.0), `MASQUE`, `Xray-core` (MPL-2.0),
/// `Hysteria 2` (MIT), and `wireguard-go` (MIT) frameworks plug directly into
/// `packetFlow` while staying under iOS's 15 MB extension memory budget.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var isCoreRunning = false

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let config = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
        let tunnelMode = (config["tunnelMode"] as? String) ?? "full-tunnel"
        let dnsServer = (config["dnsServer"] as? String) ?? "1.1.1.2"
        let bypassLAN = (config["bypassLAN"] as? Bool) ?? true
        let remoteAddress = (config["remoteAddress"] as? String) ?? "198.51.100.1"
        let trafficPadding = (config["trafficPadding"] as? Bool) ?? false
        let blockAds = (config["blockAds"] as? Bool) ?? false
        let blockTrackers = (config["blockTrackers"] as? Bool) ?? false
        _ = (trafficPadding, blockAds, blockTrackers)

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remoteAddress)
        settings.mtu = 1280

        let ipv4 = NEIPv4Settings(addresses: ["10.8.0.2"], subnetMasks: ["255.255.255.255"])
        if tunnelMode == "full-tunnel" {
            ipv4.includedRoutes = [NEIPv4Route.default()]
        }
        if bypassLAN {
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

        if tunnelMode == "full-tunnel" {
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

        if dnsServer != "system" && !dnsServer.isEmpty {
            let dnsSettings: NEDNSSettings
            if let dohURL = URL(string: dnsServer), dnsServer.hasPrefix("https://") {
                let bootstrapServers = Self.dohBootstrapServers(for: dohURL.host?.lowercased())
                let doh = NEDNSOverHTTPSSettings(servers: bootstrapServers)
                doh.serverURL = dohURL
                dnsSettings = doh
            } else {
                dnsSettings = NEDNSSettings(servers: [dnsServer])
            }
            dnsSettings.matchDomains = [""]
            settings.dnsSettings = dnsSettings
        }

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                completionHandler(error)
                return
            }
            // Hook for non-GPL TunnelCoreAdapter (Arti / MASQUE / Xray-core / Hysteria 2 / wireguard-go).
            self?.isCoreRunning = true
            completionHandler(nil)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        isCoreRunning = false
        completionHandler()
    }

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        let status = isCoreRunning ? "running" : "stopped"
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
