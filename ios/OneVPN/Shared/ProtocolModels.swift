import Foundation

enum TunnelMode: String, CaseIterable, Identifiable, Codable {
    case fullTunnel = "full-tunnel"
    case dnsOnly = "dns-only"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .fullTunnel: "Full"
        case .dnsOnly: "DNS"
        }
    }

    var displayName: String {
        switch self {
        case .fullTunnel: "Full Tunnel"
        case .dnsOnly: "DNS Only"
        }
    }
}

enum RoutingProfile: String, CaseIterable, Identifiable, Codable {
    case fullSpeed = "full-speed"
    case fullMask = "full-mask"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fullSpeed: "Full Speed"
        case .fullMask: "Full Mask"
        }
    }

    var subtitle: String {
        switch self {
        case .fullSpeed: "Maximum throughput · Direct routes"
        case .fullMask: "Maximum stealth · Obfuscated & regional bypass"
        }
    }

    var isFullMask: Bool { self == .fullMask }
}

enum SplitTunnelMode: String, CaseIterable, Identifiable, Codable {
    case exclude
    case include

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .exclude: "Protect all apps except…"
        case .include: "Protect only these apps"
        }
    }
}

enum VPNProtocol: String, CaseIterable, Identifiable, Codable {
    case automatic = "auto-stealth"
    case masque = "masque"
    case torWebTunnel = "tor-webtunnel"
    case torSnowflake = "tor-snowflake"
    case vlessReality = "vless-reality"
    case vlessXhttpCdn = "vless-xhttp-cdn"
    case hysteria2 = "hysteria2"
    case wireGuard = "wireguard"
    case openVPN = "openvpn"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .masque: "Cloudflare MASQUE"
        case .torWebTunnel: "Tor WebTunnel"
        case .torSnowflake: "Tor Snowflake"
        case .vlessReality: "VLESS Reality"
        case .vlessXhttpCdn: "VLESS XHTTP CDN"
        case .hysteria2: "Hysteria 2"
        case .wireGuard: "WireGuard"
        case .openVPN: "OpenVPN"
        }
    }

    var isFullMaskCapable: Bool {
        switch self {
        case .automatic, .torWebTunnel, .torSnowflake, .vlessReality, .vlessXhttpCdn, .hysteria2:
            true
        case .masque, .wireGuard, .openVPN:
            false
        }
    }

    static func failoverOrder(profile: RoutingProfile) -> [VPNProtocol] {
        switch profile {
        case .fullMask:
            return [.masque, .torWebTunnel, .torSnowflake, .vlessReality, .vlessXhttpCdn, .hysteria2, .wireGuard]
        case .fullSpeed:
            return [.masque, .wireGuard, .torWebTunnel, .torSnowflake, .vlessReality, .hysteria2, .vlessXhttpCdn]
        }
    }
}

enum DNSProvider: String, CaseIterable, Identifiable, Codable {
    case cloudflareStandard = "cloudflare-doh"
    case cloudflareMalware = "cloudflare-malware"
    case cloudflareFamily = "cloudflare-family"
    case nextDNS = "nextdns-doh"
    case mullvad = "mullvad-doh"
    case quad9 = "quad9-doh"
    case adguard = "adguard-doh"
    case system = "system"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cloudflareStandard: "1.1.1.1 Standard"
        case .cloudflareMalware: "1.1.1.2 Malware"
        case .cloudflareFamily: "1.1.1.3 Family"
        case .nextDNS: "NextDNS"
        case .mullvad: "Mullvad DNS"
        case .quad9: "Quad9"
        case .adguard: "AdGuard DNS"
        case .system: "System Default"
        }
    }

    var subtitle: String {
        switch self {
        case .cloudflareStandard: "Private encrypted DNS, unfiltered"
        case .cloudflareMalware: "Blocks phishing and malware"
        case .cloudflareFamily: "Blocks malware and adult sites"
        case .nextDNS: "Encrypted private DNS"
        case .mullvad: "No-log Swedish private DNS"
        case .quad9: "Swiss threat-blocking DNS"
        case .adguard: "Blocks ads and trackers"
        case .system: "Use device DNS"
        }
    }

    var endpoint: String {
        switch self {
        case .cloudflareStandard: return "https://cloudflare-dns.com/dns-query"
        case .cloudflareMalware: return "https://security.cloudflare-dns.com/dns-query"
        case .cloudflareFamily: return "https://family.cloudflare-dns.com/dns-query"
        case .nextDNS: return "https://dns.nextdns.io"
        case .mullvad: return "https://dns.mullvad.net/dns-query"
        case .quad9: return "https://dns.quad9.net/dns-query"
        case .adguard: return "https://dns.adguard-dns.com/dns-query"
        case .system: return "system"
        }
    }

    var shortLabel: String {
        switch self {
        case .cloudflareStandard: return "1.1.1.1"
        case .cloudflareMalware: return "1.1.1.2"
        case .cloudflareFamily: return "1.1.1.3"
        case .nextDNS: return "NextDNS"
        case .mullvad: return "Mullvad"
        case .quad9: return "Quad9"
        case .adguard: return "AdGuard"
        case .system: return "DNS"
        }
    }
}

struct ServerNode: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let countryCode: String
    let city: String
    let endpointHint: String
    let protocols: [String]
    let stealthRecommended: Bool
    let freeTier: Bool
    let zeroServerCost: Bool?

    /// Exits in a chosen country, through Tor.
    var isCountry: Bool { id.hasPrefix("tor-exit-") }

    /// Backup route for networks that block the usual ones.
    var isBridge: Bool {
        ["hybrid-warp-tor", "tor-webtunnel-cn", "tor-snowflake-cn"].contains(id)
    }

    /// Name shown in the server list.
    var listName: String {
        id == "auto-stealth-cn" ? "Automatic (recommended)" : name
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || [listName, city, countryCode].contains { $0.localizedStandardContains(query) }
    }
}

struct ImportedProfile: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let host: String
    let port: Int
    let vpnProtocol: VPNProtocol
    let isFullMaskCapable: Bool
    let rawConfig: String
}

enum ConnectionState: Equatable {
    case disconnected
    case connecting(attempt: Int, protocolUsed: VPNProtocol, message: String)
    case connected(since: Date, routeName: String, protocolUsed: VPNProtocol, simulated: Bool)
    case error(String)

    var visualState: ConnectionVisualState {
        switch self {
        case .disconnected, .error: .disconnected
        case .connecting: .connecting
        case .connected: .connected
        }
    }
}
