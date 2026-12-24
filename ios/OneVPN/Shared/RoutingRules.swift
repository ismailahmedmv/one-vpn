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
