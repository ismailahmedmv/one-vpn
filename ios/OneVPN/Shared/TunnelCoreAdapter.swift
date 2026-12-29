import Darwin
import Foundation

/// Non-PII runtime status snapshot shared between the packet tunnel extension
/// and the host app via the `group.app.onevpn` App Group container.
struct TunnelStatusSnapshot: Codable, Sendable, Equatable {
    let state: String
    let mode: String
    let profile: String
    let engine: String
    let endpoint: String
    let assignedIPv4: String
    let lastError: String?
    let updatedAt: Date
}

enum TunnelStatusStore {
    static let appGroupIdentifier = "group.app.onevpn"
    static let filename = "tunnel-status.json"

    static func fileURL(appGroupIdentifier: String = appGroupIdentifier) -> URL? {
        guard let caches = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("Library/Caches", isDirectory: true) else {
            return nil
        }
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        return caches.appendingPathComponent(filename)
    }

    static func write(_ snapshot: TunnelStatusSnapshot, to url: URL? = nil) {
        guard let target = url ?? fileURL() else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: target, options: .atomic)
    }

    static func read(from url: URL? = nil) -> TunnelStatusSnapshot? {
        guard let target = url ?? fileURL(),
              let data = try? Data(contentsOf: target) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(TunnelStatusSnapshot.self, from: data)
    }
}

/// Ensures `NEPacketTunnelNetworkSettings(tunnelRemoteAddress:)` receives a
/// valid IPv4 or IPv6 literal even when given a hostname or empty string.
func resolveIPv4OrIPv6Literal(_ host: String, fallback: String = "162.159.198.2") -> String {
    var cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") {
        cleaned = String(cleaned.dropFirst().dropLast())
    }
    guard !cleaned.isEmpty else { return fallback }

    var addr4 = in_addr()
    if inet_pton(AF_INET, cleaned, &addr4) == 1 {
        return cleaned
    }
    var addr6 = in6_addr()
    if inet_pton(AF_INET6, cleaned, &addr6) == 1 {
        return cleaned
    }

    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    let status = getaddrinfo(cleaned, nil, &hints, &res)
    guard status == 0, let first = res else { return fallback }
    defer { freeaddrinfo(res) }

    var ipv6Candidate: String?
    var cursor: UnsafeMutablePointer<addrinfo>? = first
    while let info = cursor {
        if info.pointee.ai_family == AF_INET, let sa = info.pointee.ai_addr {
            var v4 = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &v4, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                return String(cString: buf)
            }
        } else if info.pointee.ai_family == AF_INET6, ipv6Candidate == nil, let sa = info.pointee.ai_addr {
            var v6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if inet_ntop(AF_INET6, &v6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                ipv6Candidate = String(cString: buf)
            }
        }
        cursor = info.pointee.ai_next
    }
    return ipv6Candidate ?? fallback
}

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
    let exitCountry: String
    let useTor: Bool
    let isCustomProfile: Bool
    let cloudflareTermsAccepted: Bool
    let splitMode: String
    let customRules: [String]

    static func fromProviderConfiguration(_ config: [String: Any]) -> TunnelCoreConfig {
        let tunnelMode = (config["tunnelMode"] as? String) ?? "full-tunnel"
        let routingProfile = (config["routingProfile"] as? String) ?? "full-speed"
        let isFullMaskActive = (tunnelMode == "full-tunnel" && routingProfile == "full-mask")
        let manualPadding = (config["trafficPadding"] as? Bool) ?? false
        let manualMultiHop = (config["multiHop"] as? Bool) ?? false
        let rawConfig = (config["rawCustomConfig"] as? String)
        let normalizedRaw = (rawConfig?.isEmpty == false) ? rawConfig : nil
        let rawCountry = ((config["exitCountry"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let explicitUseTor = (config["useTor"] as? Bool) ?? false
        let effectiveUseTor = !rawCountry.isEmpty || explicitUseTor
        let isCustomProfile = (config["isCustomProfile"] as? Bool) ?? false
        let splitMode = (config["splitMode"] as? String) ?? "exclude"
        let customRules = (config["customRules"] as? [String]) ?? []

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
            rawCustomConfig: normalizedRaw,
            exitCountry: rawCountry,
            useTor: effectiveUseTor,
            isCustomProfile: isCustomProfile,
            cloudflareTermsAccepted: (config["cloudflareTermsAccepted"] as? Bool) ?? false,
            splitMode: splitMode,
            customRules: customRules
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
