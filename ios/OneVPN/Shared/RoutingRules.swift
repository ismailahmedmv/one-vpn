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
        if blockAds && adDomains.contains(where: { matches(normalized, suffix: $0) }) {
            return true
        }
        if blockTrackers && trackerDomains.contains(where: { matches(normalized, suffix: $0) }) {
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

        let matchedCustom = customRules.contains { matches(normalized, suffix: Self.normalize($0)) }
        let appDomains = AppRulePacks.domains(forAppIDs: selectedAppIDs)
        let matchedApp = appDomains.contains { matches(normalized, suffix: $0) }
        let matchedRegional = profile.isFullMask && regionalDirectEnabled &&
            regionalDirectDomains.contains { matches(normalized, suffix: $0) }

        switch splitMode {
        case .exclude:
            return matchedCustom || matchedApp || matchedRegional
        case .include:
            return !(matchedCustom || matchedApp)
        }
    }

    func matches(_ host: String, suffix: String) -> Bool {
        guard !suffix.isEmpty else { return false }
        return host == suffix || host.hasSuffix("." + suffix)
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
