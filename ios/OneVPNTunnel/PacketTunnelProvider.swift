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
                NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0")
            ]
        }
        settings.ipv4Settings = ipv4

        let dnsSettings: NEDNSSettings
        if dnsServer == "system" {
            dnsSettings = NEDNSSettings(servers: [])
        } else if let dohURL = URL(string: dnsServer), dnsServer.hasPrefix("https://") {
            let doh = NEDNSOverHTTPSSettings(servers: ["1.1.1.2", "1.0.0.2"])
            doh.serverURL = dohURL
            dnsSettings = doh
        } else {
            dnsSettings = NEDNSSettings(servers: [dnsServer])
        }
        dnsSettings.matchDomains = [""]
        settings.dnsSettings = dnsSettings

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
}
