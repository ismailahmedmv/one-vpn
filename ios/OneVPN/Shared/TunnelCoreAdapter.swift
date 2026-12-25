import Foundation

/// Normalized tunnel configuration passed into an Apple `TunnelCoreAdapter`
/// implementation inside `OneVPNTunnel` / `OneVPNMacTunnel`.
struct TunnelCoreConfig: Sendable, Equatable {
    let tunnelMode: String
    let routingProfile: String
    let protocolName: String
    let remoteAddress: String
    let dnsServer: String
    let bypassLAN: Bool
    let killSwitch: Bool
    let postQuantum: Bool
    let trafficPadding: Bool
    let multiHop: Bool
    let tlsFragmentation: Bool
    let blockAds: Bool
    let blockTrackers: Bool
    let rawCustomConfig: String?

    static func fromProviderConfiguration(_ config: [String: Any]) -> TunnelCoreConfig {
        let tunnelMode = (config["tunnelMode"] as? String) ?? "full-tunnel"
        let routingProfile = (config["routingProfile"] as? String) ?? "full-speed"
        let isFullMaskActive = (tunnelMode == "full-tunnel" && routingProfile == "full-mask")
        let manualPadding = (config["trafficPadding"] as? Bool) ?? false
        let manualMultiHop = (config["multiHop"] as? Bool) ?? false
        let rawConfig = (config["rawCustomConfig"] as? String)
        let normalizedRaw = (rawConfig?.isEmpty == false) ? rawConfig : nil

        return TunnelCoreConfig(
            tunnelMode: tunnelMode,
            routingProfile: routingProfile,
            protocolName: (config["protocol"] as? String) ?? "auto-stealth",
            remoteAddress: (config["remoteAddress"] as? String) ?? "198.51.100.1",
            dnsServer: (config["dnsServer"] as? String) ?? "1.1.1.2",
            bypassLAN: (config["bypassLAN"] as? Bool) ?? true,
            killSwitch: (config["killSwitch"] as? Bool) ?? true,
            postQuantum: (config["postQuantum"] as? Bool) ?? true,
            trafficPadding: manualPadding || isFullMaskActive,
            multiHop: manualMultiHop && isFullMaskActive,
            tlsFragmentation: (config["tlsFragmentation"] as? Bool) ?? true,
            blockAds: (config["blockAds"] as? Bool) ?? false,
            blockTrackers: (config["blockTrackers"] as? Bool) ?? false,
            rawCustomConfig: normalizedRaw
        )
    }
}

/// Clean non-GPL engine boundary for prebuilt `.xcframework` packet-tunnel cores
/// (`usque` MIT, `Leaf` Apache-2.0, `IPtProxy` MIT, `Arti` MIT/Apache-2.0,
/// `Xray-core` MPL-2.0, `Hysteria 2` MIT, `wireguard-go` MIT).
protocol TunnelCoreAdapter: AnyObject {
    var engineName: String { get }
    var licenseName: String { get }
    var forwardsPackets: Bool { get }
    var isRunning: Bool { get }
    func start(with config: TunnelCoreConfig) throws
    func stop()
}

/// Default local adapter used until a prebuilt `.xcframework` transport engine
/// is bundled into the app extension. Keeps lifecycle, DNS/IPv6 settings, and
/// status reporting deterministic while staying well below the 50 MB limit.
final class LocalFallbackTunnelAdapter: TunnelCoreAdapter {
    private let lock = NSLock()
    private var running = false
    private var activeConfig: TunnelCoreConfig?

    let engineName = "onevpn-local-adapter"
    let licenseName = "MIT"
    let forwardsPackets = false

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var lastConfig: TunnelCoreConfig? {
        lock.lock()
        defer { lock.unlock() }
        return activeConfig
    }

    func start(with config: TunnelCoreConfig) throws {
        lock.lock()
        defer { lock.unlock() }
        activeConfig = config
        running = true
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        running = false
    }
}
