import Foundation
import Observation

/// Loads the bundled regional direct-routing suffix list and evaluates domain/IP
/// split-tunneling decisions cleanly on both app and unit tests.
@Observable
final class RoutingRules {
    let regionalDirectDomains: Set<String>
    let adDomains: Set<String>
    let trackerDomains: Set<String>

    init(bundle: Bundle = .main) {
        self.regionalDirectDomains = Self.loadList(named: "regional-direct-domains", in: bundle)
        self.adDomains = Self.loadList(named: "ad-domains", in: bundle)
        self.trackerDomains = Self.loadList(named: "tracker-domains", in: bundle)
    }

    init(
        domains: Set<String>,
        adDomains: Set<String> = [],
        trackerDomains: Set<String> = []
    ) {
        self.regionalDirectDomains = Set(domains.map(Self.normalize))
        self.adDomains = Set(adDomains.map(Self.normalize))
        self.trackerDomains = Set(trackerDomains.map(Self.normalize))
    }

    private static func loadList(named resource: String, in bundle: Bundle) -> Set<String> {
        guard let url = bundle.url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return Set(
            text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        )
    }

    /// Evaluates optional DNS-level ad and tracker blocking lists adapted from One Browser.
    func shouldBlockDomain(
        _ host: String,
        blockAds: Bool,
        blockTrackers: Bool
    ) -> Bool {
        let normalized = Self.normalize(host)
        guard !normalized.isEmpty else { return false }
        if blockAds && Self.containsSuffix(normalized, in: adDomains) {
            return true
        }
        if blockTrackers && Self.containsSuffix(normalized, in: trackerDomains) {
            return true
        }
        return false
    }

    static func normalize(_ host: String) -> String {
        var clean = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if clean.hasSuffix(".") { clean.removeLast() }
        if clean.hasPrefix("www.") { clean.removeFirst(4) }
        return clean
    }

    func shouldBypass(
        host: String,
        profile: RoutingProfile,
        regionalDirectEnabled: Bool = true,
        customRules: [String] = [],
        selectedAppIDs: [String] = [],
        splitMode: SplitTunnelMode = .exclude
    ) -> Bool {
        let normalized = Self.normalize(host)
        if normalized.isEmpty { return false }

        let customSet = Set(customRules.map(Self.normalize).filter { !$0.isEmpty })
        let matchedCustom = Self.containsSuffix(normalized, in: customSet)
        let appDomains = AppRulePacks.domains(forAppIDs: selectedAppIDs)
        let matchedApp = Self.containsSuffix(normalized, in: appDomains)
        let matchedRegional = profile.isFullMask && regionalDirectEnabled &&
            Self.containsSuffix(normalized, in: regionalDirectDomains)

        switch splitMode {
        case .exclude:
            return matchedCustom || matchedApp || matchedRegional
        case .include:
            return !(matchedCustom || matchedApp)
        }
    }

    /// O(labels) dot-suffix lookup against a pre-normalized domain set.
    static func containsSuffix(_ normalizedHost: String, in domains: Set<String>) -> Bool {
        guard !normalizedHost.isEmpty, !domains.isEmpty else { return false }
        if domains.contains(normalizedHost) {
            return true
        }
        var cursor = normalizedHost.startIndex
        while let dot = normalizedHost[cursor...].firstIndex(of: ".") {
            let next = normalizedHost.index(after: dot)
            if next < normalizedHost.endIndex {
                let suffix = String(normalizedHost[next...])
                if domains.contains(suffix) {
                    return true
                }
            }
            cursor = next
        }
        return false
    }

    func matches(_ host: String, suffix: String) -> Bool {
        guard !suffix.isEmpty else { return false }
        return host == suffix || host.hasSuffix("." + suffix)
    }

    /// Validates a domain name, IPv4/IPv6 literal, or IPv4/IPv6 CIDR string.
    static func isValidRule(_ raw: String) -> Bool {
        let cleaned = normalize(raw)
        guard !cleaned.isEmpty else { return false }
        if parseIPv4CIDR(cleaned) != nil || parseIPv6CIDR(cleaned) != nil {
            return true
        }
        var addr4 = in_addr()
        if inet_pton(AF_INET, cleaned, &addr4) == 1 { return true }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, cleaned, &addr6) == 1 { return true }
        guard cleaned.contains("."), !cleaned.contains(" "), !cleaned.contains("/") else {
            return false
        }
        let labels = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy { label in
            !label.isEmpty &&
            label.count <= 63 &&
            !label.hasPrefix("-") &&
            !label.hasSuffix("-") &&
            label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    static func parseIPv4CIDR(_ raw: String) -> (address: String, subnetMask: String)? {
        let cleaned = normalize(raw)
        let parts = cleaned.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]), (0...32).contains(prefix) else {
            return nil
        }
        let ip = String(parts[0])
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return nil }
        let maskInt: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - prefix))
        let mask = "\((maskInt >> 24) & 0xFF).\((maskInt >> 16) & 0xFF).\((maskInt >> 8) & 0xFF).\(maskInt & 0xFF)"
        return (ip, mask)
    }

    static func parseIPv6CIDR(_ raw: String) -> (address: String, prefixLength: Int)? {
        let cleaned = normalize(raw)
        let parts = cleaned.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]), (0...128).contains(prefix) else {
            return nil
        }
        let ip = String(parts[0])
        var addr = in6_addr()
        guard inet_pton(AF_INET6, ip, &addr) == 1 else { return nil }
        return (ip, prefix)
    }

    /// Detects RFC1918, CGNAT, loopback, and link-local IPv4 addresses.
    static func isPrivateIPv4(_ address: String) -> Bool {
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        let a = octets[0], b = octets[1]
        if a == 10 || a == 127 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a == 169 && b == 254 { return true }
        return false
    }
}
