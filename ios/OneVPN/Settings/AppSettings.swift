import Foundation
import Observation

/// User settings persisted in UserDefaults (accepting an injected suite for
/// isolated unit tests, matching One Browser).
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let theme = "appTheme"
        static let tunnelMode = "tunnelMode"
        static let routingProfile = "routingProfile"
        static let preferredProtocol = "preferredProtocol"
        static let dnsProvider = "dnsProvider"
        static let selectedRouteId = "selectedRouteId"
        static let multiHop = "multiHop"
        static let splitMode = "splitMode"
        static let regionalDirectBypass = "regionalDirectBypass"
        static let lanBypass = "lanBypass"
        static let trustedWifiPause = "trustedWifiPause"
        static let excludedSplitApps = "excludedSplitApps"
        static let includedSplitApps = "includedSplitApps"
        /// Read only by `migrateLegacySplitApps`: version 1.0.9, then 1.0.8 and older.
        static let legacySplitApps = "splitApps"
        static let legacySelectedAppIDs = "selectedAppIDs"
        static let hasSeenTrustCard = "hasSeenTrustCard"
        static let acceptedCloudflareTerms = "acceptedCloudflareTerms"
        static let customRules = "customRules"
        static let tlsFragmentation = "tlsFragmentation"
        static let autoHotSwap = "autoHotSwap"
        static let killSwitch = "killSwitch"
        static let postQuantum = "postQuantum"
        static let trafficPadding = "trafficPadding"
        static let blockAds = "blockAds"
        static let blockTrackers = "blockTrackers"
        static let faceIDLock = "faceIDLock"
        static let anonymousID = "anonymousID"
        static let customProfiles = "customProfiles"
    }

    private let defaults: UserDefaults
    private let secretStore: any ProfileSecretStore

    var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: Key.theme) }
    }
    var tunnelMode: TunnelMode {
        didSet { defaults.set(tunnelMode.rawValue, forKey: Key.tunnelMode) }
    }
    var routingProfile: RoutingProfile {
        didSet { defaults.set(routingProfile.rawValue, forKey: Key.routingProfile) }
    }
    var preferredProtocol: VPNProtocol {
        didSet { defaults.set(preferredProtocol.rawValue, forKey: Key.preferredProtocol) }
    }
    var dnsProvider: DNSProvider {
        didSet { defaults.set(dnsProvider.rawValue, forKey: Key.dnsProvider) }
    }
    var selectedRouteId: String {
        didSet { defaults.set(selectedRouteId, forKey: Key.selectedRouteId) }
    }
    var multiHop: Bool {
        didSet { defaults.set(multiHop, forKey: Key.multiHop) }
    }
    var splitMode: SplitTunnelMode {
        didSet { defaults.set(splitMode.rawValue, forKey: Key.splitMode) }
    }
    var regionalDirectBypass: Bool {
        didSet { defaults.set(regionalDirectBypass, forKey: Key.regionalDirectBypass) }
    }
    var lanBypass: Bool {
        didSet { defaults.set(lanBypass, forKey: Key.lanBypass) }
    }
    var trustedWifiPause: Bool {
        didSet { defaults.set(trustedWifiPause, forKey: Key.trustedWifiPause) }
    }
    var excludedSplitApps: [SplitAppEntry] {
        didSet {
            if let data = try? JSONEncoder().encode(excludedSplitApps) {
                defaults.set(data, forKey: Key.excludedSplitApps)
            }
        }
    }
    var includedSplitApps: [SplitAppEntry] {
        didSet {
            if let data = try? JSONEncoder().encode(includedSplitApps) {
                defaults.set(data, forKey: Key.includedSplitApps)
            }
        }
    }
    /// Active mode's app list; switching between Exceptions and Allow Only preserves both lists separately.
    var splitApps: [SplitAppEntry] {
        get { splitMode == .exclude ? excludedSplitApps : includedSplitApps }
        set {
            if splitMode == .exclude {
                excludedSplitApps = newValue
            } else {
                includedSplitApps = newValue
            }
        }
    }
    var selectedAppIDs: [String] {
        splitApps.map(\.id)
    }
    /// One-line summary of the app rules for the home screen.
    var splitSummary: String {
        let count = splitApps.count
        switch splitMode {
        case .exclude:
            if count == 0 { return "All apps protected" }
            return count == 1 ? "1 app skips the VPN" : "\(count) apps skip the VPN"
        case .include:
            if count == 0 { return "No apps selected" }
            return "Only \(count) \(count == 1 ? "app" : "apps") protected"
        }
    }
    var hasSeenTrustCard: Bool {
        didSet { defaults.set(hasSeenTrustCard, forKey: Key.hasSeenTrustCard) }
    }
    /// Version of Cloudflare's terms the user accepted, or empty.
    var acceptedCloudflareTerms: String {
        didSet { defaults.set(acceptedCloudflareTerms, forKey: Key.acceptedCloudflareTerms) }
    }
    var hasAcceptedCloudflareTerms: Bool {
        acceptedCloudflareTerms == CloudflareTerms.version
    }
    var customRules: [String] {
        didSet { defaults.set(customRules, forKey: Key.customRules) }
    }
    var tlsFragmentation: Bool {
        didSet { defaults.set(tlsFragmentation, forKey: Key.tlsFragmentation) }
    }
    var autoHotSwap: Bool {
        didSet { defaults.set(autoHotSwap, forKey: Key.autoHotSwap) }
    }
    var killSwitch: Bool {
        didSet { defaults.set(killSwitch, forKey: Key.killSwitch) }
    }
    var postQuantum: Bool {
        didSet { defaults.set(postQuantum, forKey: Key.postQuantum) }
    }
    var trafficPadding: Bool {
        didSet { defaults.set(trafficPadding, forKey: Key.trafficPadding) }
    }
    var blockAds: Bool {
        didSet { defaults.set(blockAds, forKey: Key.blockAds) }
    }
    var blockTrackers: Bool {
        didSet { defaults.set(blockTrackers, forKey: Key.blockTrackers) }
    }
    var faceIDLock: Bool {
        didSet { defaults.set(faceIDLock, forKey: Key.faceIDLock) }
    }
    var anonymousID: String {
        didSet { defaults.set(anonymousID, forKey: Key.anonymousID) }
    }
    var customProfiles: [ImportedProfile] {
        didSet {
            persistSanitizedProfiles(customProfiles)
        }
    }

    init(
        defaults: UserDefaults = .standard,
        secretStore: any ProfileSecretStore = KeychainProfileSecretStore()
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        defaults.register(defaults: [
            Key.regionalDirectBypass: false,
            Key.lanBypass: true,
            Key.tlsFragmentation: true,
            Key.autoHotSwap: true,
            Key.killSwitch: true,
            Key.postQuantum: true,
            Key.trafficPadding: false,
            Key.blockAds: false,
            Key.blockTrackers: false,
            Key.faceIDLock: false,
            Key.multiHop: false,
            Key.trustedWifiPause: false
        ])

        Self.migrateLegacySplitApps(in: defaults)

        theme = AppTheme(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? .system
        tunnelMode = TunnelMode(rawValue: defaults.string(forKey: Key.tunnelMode) ?? "") ?? .fullTunnel
        routingProfile = RoutingProfile(rawValue: defaults.string(forKey: Key.routingProfile) ?? "") ?? .fullSpeed
        preferredProtocol = VPNProtocol(rawValue: defaults.string(forKey: Key.preferredProtocol) ?? "") ?? .automatic
        dnsProvider = DNSProvider(rawValue: defaults.string(forKey: Key.dnsProvider) ?? "") ?? .cloudflareMalware
        selectedRouteId = defaults.string(forKey: Key.selectedRouteId) ?? "auto-stealth-cn"
        multiHop = defaults.bool(forKey: Key.multiHop)
        splitMode = SplitTunnelMode(rawValue: defaults.string(forKey: Key.splitMode) ?? "") ?? .exclude
        regionalDirectBypass = defaults.bool(forKey: Key.regionalDirectBypass)
        lanBypass = defaults.bool(forKey: Key.lanBypass)
        trustedWifiPause = defaults.bool(forKey: Key.trustedWifiPause)
        if let data = defaults.data(forKey: Key.excludedSplitApps),
           let decoded = try? JSONDecoder().decode([SplitAppEntry].self, from: data) {
            excludedSplitApps = decoded
        } else {
            excludedSplitApps = []
        }
        if let data = defaults.data(forKey: Key.includedSplitApps),
           let decoded = try? JSONDecoder().decode([SplitAppEntry].self, from: data) {
            includedSplitApps = decoded
        } else {
            includedSplitApps = []
        }
        hasSeenTrustCard = defaults.bool(forKey: Key.hasSeenTrustCard)
        acceptedCloudflareTerms = defaults.string(forKey: Key.acceptedCloudflareTerms) ?? ""
        customRules = defaults.stringArray(forKey: Key.customRules) ?? []
        tlsFragmentation = defaults.bool(forKey: Key.tlsFragmentation)
        autoHotSwap = defaults.bool(forKey: Key.autoHotSwap)
        killSwitch = defaults.bool(forKey: Key.killSwitch)
        postQuantum = defaults.bool(forKey: Key.postQuantum)
        trafficPadding = defaults.bool(forKey: Key.trafficPadding)
        blockAds = defaults.bool(forKey: Key.blockAds)
        blockTrackers = defaults.bool(forKey: Key.blockTrackers)
        faceIDLock = defaults.bool(forKey: Key.faceIDLock)

        if let existing = defaults.string(forKey: Key.anonymousID), !existing.isEmpty {
            anonymousID = existing
        } else {
            let generated = Self.generateAnonymousID()
            anonymousID = generated
            defaults.set(generated, forKey: Key.anonymousID)
        }

        if let data = defaults.data(forKey: Key.customProfiles),
           let decoded = try? JSONDecoder().decode([ImportedProfile].self, from: data) {
            var migrated = false
            customProfiles = decoded.map { profile in
                if !profile.rawConfig.isEmpty {
                    secretStore.saveSecret(profile.rawConfig, for: profile.id)
                    migrated = true
                    return Self.sanitized(profile)
                }
                return profile
            }
            if migrated {
                persistSanitizedProfiles(customProfiles)
            }
        } else {
            customProfiles = []
        }
    }

    /// Versions up to 1.0.9 kept one app list for both modes. Moves it to the
    /// active mode's list, once, so an update never drops the user's choices.
    /// The old keys stay in place, unread, so going back to an old version works.
    private static func migrateLegacySplitApps(in defaults: UserDefaults) {
        guard defaults.object(forKey: Key.excludedSplitApps) == nil,
              defaults.object(forKey: Key.includedSplitApps) == nil else { return }

        let legacy: [SplitAppEntry]
        if let data = defaults.data(forKey: Key.legacySplitApps),
           let decoded = try? JSONDecoder().decode([SplitAppEntry].self, from: data) {
            legacy = decoded
        } else if let ids = defaults.stringArray(forKey: Key.legacySelectedAppIDs) {
            legacy = ids.map { id in
                guard let pack = AppRulePacks.all.first(where: { $0.id == id }) else {
                    return SplitAppEntry(id: id, name: id, kind: .custom)
                }
                return SplitAppEntry(id: pack.id, name: pack.name, kind: .catalog, domains: pack.domains)
            }
        } else {
            return
        }

        guard let data = try? JSONEncoder().encode(legacy) else { return }
        let mode = SplitTunnelMode(rawValue: defaults.string(forKey: Key.splitMode) ?? "") ?? .exclude
        defaults.set(data, forKey: mode == .exclude ? Key.excludedSplitApps : Key.includedSplitApps)
    }

    func regenerateAnonymousID() {
        anonymousID = Self.generateAnonymousID()
    }

    func isAppSelected(_ id: String) -> Bool {
        splitApps.contains { $0.id == id }
    }

    func addSplitApp(_ app: SplitAppEntry) {
        guard !splitApps.contains(where: { $0.id == app.id }) else { return }
        splitApps.append(app)
        splitApps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func removeSplitApp(id: String) {
        let removed = splitApps.first { $0.id == id }
        splitApps.removeAll { $0.id == id }
        if let removed, removed.kind == .custom, !removed.domains.isEmpty {
            let stillOwned = Set(
                (excludedSplitApps + includedSplitApps)
                    .filter { $0.kind == .custom }
                    .flatMap(\.domains)
            )
            for domain in removed.domains where !stillOwned.contains(domain) {
                removeCustomRule(domain)
            }
        }
    }

    func toggleApp(_ id: String) {
        if isAppSelected(id) {
            removeSplitApp(id: id)
        } else if let pack = AppRulePacks.all.first(where: { $0.id == id }) {
            addSplitApp(
                SplitAppEntry(
                    id: pack.id,
                    name: pack.name,
                    kind: .catalog,
                    domains: pack.domains
                )
            )
        } else {
            addSplitApp(
                SplitAppEntry(
                    id: id,
                    name: id,
                    kind: .custom
                )
            )
        }
    }

    func addCustomRule(_ rule: String) {
        let normalized = RoutingRules.normalize(rule)
        guard !normalized.isEmpty, !customRules.contains(normalized) else { return }
        customRules.append(normalized)
    }

    func removeCustomRule(_ rule: String) {
        customRules.removeAll { $0 == rule }
    }

    func rawConfig(for profileID: String) -> String? {
        secretStore.loadSecret(for: profileID)
    }

    func addProfile(_ profile: ImportedProfile) {
        if !profile.rawConfig.isEmpty {
            secretStore.saveSecret(profile.rawConfig, for: profile.id)
        }
        customProfiles.insert(Self.sanitized(profile), at: 0)
        selectedRouteId = profile.id
    }

    func removeProfile(_ profile: ImportedProfile) {
        secretStore.deleteSecret(for: profile.id)
        customProfiles.removeAll { $0.id == profile.id }
        if selectedRouteId == profile.id {
            selectedRouteId = "auto-stealth-cn"
        }
    }

    private func persistSanitizedProfiles(_ profiles: [ImportedProfile]) {
        let stripped = profiles.map(Self.sanitized)
        if let data = try? JSONEncoder().encode(stripped) {
            defaults.set(data, forKey: Key.customProfiles)
        }
    }

    private static func sanitized(_ profile: ImportedProfile) -> ImportedProfile {
        ImportedProfile(
            id: profile.id,
            name: profile.name,
            host: profile.host,
            port: profile.port,
            vpnProtocol: profile.vpnProtocol,
            isFullMaskCapable: profile.isFullMaskCapable,
            rawConfig: ""
        )
    }

    static func generateAnonymousID() -> String {
        (0..<4)
            .map { _ in String(Int.random(in: 1000...9999)) }
            .joined(separator: " ")
    }
}
