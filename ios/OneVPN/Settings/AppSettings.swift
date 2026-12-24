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
        static let selectedAppIDs = "selectedAppIDs"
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
    var selectedAppIDs: [String] {
        didSet { defaults.set(selectedAppIDs, forKey: Key.selectedAppIDs) }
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
            if let data = try? JSONEncoder().encode(customProfiles) {
                defaults.set(data, forKey: Key.customProfiles)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.regionalDirectBypass: true,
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

        theme = AppTheme(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? .light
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
        selectedAppIDs = defaults.stringArray(forKey: Key.selectedAppIDs) ?? AppRulePacks.defaultExcludedIds
        customRules = defaults.stringArray(forKey: Key.customRules) ?? ["home-nas.local", "192.168.10.0/24"]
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
            customProfiles = decoded
        } else {
            customProfiles = []
        }
    }

    func regenerateAnonymousID() {
        anonymousID = Self.generateAnonymousID()
    }

    func isAppSelected(_ id: String) -> Bool {
        selectedAppIDs.contains(id)
    }

    func toggleApp(_ id: String) {
        if let index = selectedAppIDs.firstIndex(of: id) {
            selectedAppIDs.remove(at: index)
        } else {
            selectedAppIDs.append(id)
            selectedAppIDs.sort()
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

    func addProfile(_ profile: ImportedProfile) {
        customProfiles.insert(profile, at: 0)
        selectedRouteId = profile.id
    }

    func removeProfile(_ profile: ImportedProfile) {
        customProfiles.removeAll { $0.id == profile.id }
        if selectedRouteId == profile.id {
            selectedRouteId = "auto-stealth-cn"
        }
    }

    static func generateAnonymousID() -> String {
        (0..<4)
            .map { _ in String(Int.random(in: 1000...9999)) }
            .joined(separator: " ")
    }
}
