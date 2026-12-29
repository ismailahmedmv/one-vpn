import Foundation
@preconcurrency import NetworkExtension
import Observation

@MainActor
@Observable
final class VPNStore {
    static let tunnelBundleIdentifier = "app.onevpn.mac.tunnel"

    let settings: AppSettings
    let catalog: ServerCatalog
    let routingRules: RoutingRules
    let useSystemTunnel: Bool

    private(set) var state: ConnectionState = .disconnected
    /// True while the app must show Cloudflare's terms before it can connect.
    private(set) var isAskingForCloudflareTerms = false
    @ObservationIgnored private var stopWaitingForTerms: MasterStop?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var settingsChangeTask: Task<Void, Never>?
    private var switchGeneration: Int = 0
    private var isSwitchingTunnel = false
    private var lastConnectAttemptAt: Date?
    @ObservationIgnored private nonisolated(unsafe) var statusObserver: (any NSObjectProtocol)?
    private var lastRequestedRouteName: String = "Automatic"
    private var lastRequestedProtocol: VPNProtocol = .automatic
    @ObservationIgnored private var activeManager: NETunnelProviderManager?

    init(
        settings: AppSettings,
        catalog: ServerCatalog,
        routingRules: RoutingRules,
        useSystemTunnel: Bool? = nil
    ) {
        self.settings = settings
        self.catalog = catalog
        self.routingRules = routingRules
        let resolvedUseSystem: Bool
        if let useSystemTunnel {
            resolvedUseSystem = useSystemTunnel
        } else {
            #if DEBUG
            resolvedUseSystem = false
            #else
            resolvedUseSystem = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            #endif
        }
        self.useSystemTunnel = resolvedUseSystem
        if resolvedUseSystem {
            setupStatusObserver()
            syncExistingManagerStatus()
        }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    var isFullMaskActive: Bool {
        settings.tunnelMode == .fullTunnel && settings.routingProfile == .fullMask
    }

    /// Traffic padding activates automatically in Full Mask mode to conceal packet timing and size patterns.
    var effectiveTrafficPadding: Bool {
        settings.trafficPadding || isFullMaskActive
    }

    var effectiveMultiHop: Bool {
        settings.multiHop && isFullMaskActive
    }

    var activeRouteTitle: String {
        if let profile = settings.customProfiles.first(where: { $0.id == settings.selectedRouteId }) {
            return profile.name
        }
        let node = catalog.route(withID: settings.selectedRouteId) ?? catalog.servers.first
        return node?.name ?? "Automatic"
    }

    enum MasterStop: Int, CaseIterable, Identifiable {
        case off = 0
        case dnsOnly = 1
        case fullSpeed = 2
        case fullMask = 3

        var id: Int { rawValue }

        var shortLabel: String {
            switch self {
            case .off: return "Off"
            case .dnsOnly: return "Safe DNS"
            case .fullSpeed: return "Fast"
            case .fullMask: return "Private"
            }
        }

        var displayName: String {
            switch self {
            case .off: return "Off"
            case .dnsOnly: return "Safe DNS"
            case .fullSpeed: return "Fast"
            case .fullMask: return "Private"
            }
        }

        /// One plain sentence on what the mode does.
        var hint: String {
            switch self {
            case .off: return "Not protected."
            case .dnsOnly: return "Hides which sites you look up. Doesn't hide your IP."
            case .fullSpeed: return "Encrypts everything. Best speed."
            case .fullMask: return "Also hides your location. Slower."
            }
        }
    }

    var currentStop: MasterStop {
        switch state {
        case .disconnected, .error:
            return .off
        case .connecting, .connected:
            return lastChosenStop
        }
    }

    /// The mode last turned on, kept while off so "Try again" can return to it.
    var lastChosenStop: MasterStop {
        if settings.tunnelMode == .dnsOnly {
            return .dnsOnly
        }
        return settings.routingProfile == .fullMask ? .fullMask : .fullSpeed
    }

    var isActive: Bool {
        currentStop != .off
    }

    var menuBarSymbolName: String {
        switch currentStop {
        case .off: return "shield"
        case .dnsOnly: return "lock.icloud.fill"
        case .fullSpeed: return "bolt.shield.fill"
        case .fullMask: return "checkmark.shield.fill"
        }
    }

    var statusTitle: String {
        switch state {
        case .disconnected:
            return "Not protected"
        case .connecting:
            return "Connecting…"
        case .connected(_, let routeName, _, let simulated):
            return simulated ? "Simulated · \(routeName)" : "Protected · \(routeName)"
        case .error:
            return "Connection Error"
        }
    }

    var statusSubtitle: String {
        switch state {
        case .disconnected:
            return "Drag or tap the dots below"
        case .connecting(_, _, let message):
            return message
        case .connected:
            return currentStop.hint
        case .error(let message):
            return message
        }
    }

    func selectMasterStop(_ stop: MasterStop) {
        let mode = settings.tunnelMode
        let profile = settings.routingProfile
        let route = settings.selectedRouteId
        switch stop {
        case .off:
            disconnect()
        case .dnsOnly:
            settings.tunnelMode = .dnsOnly
            connect()
        case .fullSpeed:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullSpeed
            if settings.selectedRouteId.hasPrefix("tor-exit-") {
                settings.selectedRouteId = "auto-stealth-cn"
            }
            connect()
        case .fullMask:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullMask
            if settings.selectedRouteId == "cf-warp-masque" {
                settings.selectedRouteId = "auto-stealth-cn"
            }
            connect()
        }
        if isAskingForCloudflareTerms {
            // Nothing has changed until the user accepts.
            settings.tunnelMode = mode
            settings.routingProfile = profile
            settings.selectedRouteId = route
            stopWaitingForTerms = stop
        }
    }

    /// Only Cloudflare's own network needs its terms: not Safe DNS, Tor or imported profiles.
    var needsCloudflareTerms: Bool {
        guard settings.tunnelMode == .fullTunnel, !settings.hasAcceptedCloudflareTerms else { return false }
        let customProfile = settings.customProfiles.first { $0.id == settings.selectedRouteId }
        return customProfile == nil && !Self.shouldUseTorEngine(
            selectedNode: catalog.route(withID: settings.selectedRouteId),
            customProfile: nil,
            routingProfile: settings.routingProfile
        )
    }

    func acceptCloudflareTerms() {
        settings.acceptedCloudflareTerms = CloudflareTerms.version
        isAskingForCloudflareTerms = false
        if let stop = stopWaitingForTerms {
            stopWaitingForTerms = nil
            selectMasterStop(stop)
        } else {
            connect()
        }
    }

    func declineCloudflareTerms() {
        isAskingForCloudflareTerms = false
        stopWaitingForTerms = nil
    }

    func reconnectIfActive() {
        guard isActive else { return }
        connect()
    }

    func applySettingsChange() {
        settingsChangeTask?.cancel()
        guard isActive else { return }
        settingsChangeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.reconnectIfActive()
        }
    }

    func toggleConnection() {
        switch state {
        case .disconnected, .error:
            connect()
        case .connecting, .connected:
            disconnect()
        }
    }

    func connect(simulateFullMaskFailover: Bool = false) {
        stopWaitingForTerms = nil
        isAskingForCloudflareTerms = needsCloudflareTerms
        guard !isAskingForCloudflareTerms else { return }
        connectTask?.cancel()
        let selectedNode = catalog.route(withID: settings.selectedRouteId)
        let customProfile = settings.customProfiles.first(where: { $0.id == settings.selectedRouteId })
        let routeName = customProfile?.name ?? selectedNode?.name ?? "Automatic"

        if settings.tunnelMode == .dnsOnly {
            if !useSystemTunnel {
                let providerName = settings.dnsProvider.displayName
                state = .connecting(attempt: 1, protocolUsed: .automatic, message: "Starting \(providerName)…")
                connectTask = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    state = .connected(since: Date(), routeName: providerName, protocolUsed: .automatic, simulated: true)
                }
                return
            }
            startSystemTunnel(routeName: settings.dnsProvider.displayName, chosenProtocol: .automatic, host: "1.1.1.2")
            return
        }

        let ladder: [VPNProtocol]
        if let customProfile {
            ladder = [customProfile.vpnProtocol]
        } else {
            ladder = catalog.failoverSequence(
                for: selectedNode,
                profile: settings.routingProfile,
                preferred: settings.preferredProtocol
            )
        }

        if !useSystemTunnel {
            let steps = ladder.isEmpty ? [.masque] : ladder
            let firstCandidate = steps[0]
            state = .connecting(attempt: 1, protocolUsed: firstCandidate, message: "Connecting via \(firstCandidate.displayName)…")
            connectTask = Task {
                let maxAttempts = simulateFullMaskFailover ? min(3, steps.count) : 1
                for index in 0..<maxAttempts {
                    let candidate = steps[index]
                    let stepMessage = index == 0
                        ? "Connecting via \(candidate.displayName)…"
                        : "Restricted · Trying \(candidate.displayName)…"
                    state = .connecting(attempt: index + 1, protocolUsed: candidate, message: stepMessage)
                    try? await Task.sleep(for: .milliseconds(simulateFullMaskFailover ? 550 : 400))
                    guard !Task.isCancelled else { return }
                }
                let winner = steps[max(0, maxAttempts - 1)]
                state = .connected(since: Date(), routeName: routeName, protocolUsed: winner, simulated: true)
            }
            return
        }

        let chosen = ladder.first ?? .torWebTunnel
        let host = customProfile?.host ?? selectedNode?.endpointHint ?? "198.51.100.1"
        let customRaw = customProfile.flatMap { settings.rawConfig(for: $0.id) }
        let exitCountry = (selectedNode?.id.hasPrefix("tor-exit-") == true)
            ? (selectedNode?.countryCode.uppercased() ?? "")
            : ""
        let useTor = Self.shouldUseTorEngine(
            selectedNode: selectedNode,
            customProfile: customProfile,
            routingProfile: settings.routingProfile
        )
        startSystemTunnel(
            routeName: routeName,
            chosenProtocol: chosen,
            host: host,
            rawCustomConfig: customRaw,
            exitCountry: exitCountry,
            useTor: useTor,
            isCustomProfile: customProfile != nil
        )
    }

    static func shouldUseTorEngine(
        selectedNode: ServerNode?,
        customProfile: ImportedProfile?,
        routingProfile: RoutingProfile
    ) -> Bool {
        if customProfile != nil {
            return false
        }
        guard let id = selectedNode?.id else {
            return routingProfile == .fullMask
        }
        if id.hasPrefix("tor-exit-") || id.hasPrefix("tor-") || id == "hybrid-warp-tor" {
            return true
        }
        if routingProfile == .fullMask && id != "cf-warp-masque" {
            return true
        }
        return false
    }

    func disconnect() {
        declineCloudflareTerms()
        switchGeneration += 1
        let generation = switchGeneration
        isSwitchingTunnel = false
        lastConnectAttemptAt = nil
        connectTask?.cancel()
        connectTask = nil
        if useSystemTunnel {
            let bundleID = Self.tunnelBundleIdentifier
            NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
                Task { @MainActor in
                    guard let self, generation == self.switchGeneration else { return }
                    managers?.first(where: {
                        ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
                    })?.connection.stopVPNTunnel()
                }
            }
        }
        state = .disconnected
    }

    private func setupStatusObserver() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let connection = notification.object as? NEVPNConnection else { return }
            let status = connection.status
            let connectedDate = connection.connectedDate
            Task { @MainActor in
                guard let self else { return }
                if let activeManager = self.activeManager, connection !== activeManager.connection {
                    return
                }
                self.applySystemVPNStatus(status, connectedDate: connectedDate)
            }
        }
    }

    private func syncExistingManagerStatus() {
        let bundleID = Self.tunnelBundleIdentifier
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
            Task { @MainActor in
                guard let self else { return }
                guard let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
                }) else {
                    return
                }
                self.activeManager = manager
                let rawConfig = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
                let mode = (rawConfig["tunnelMode"] as? String) ?? self.settings.tunnelMode.rawValue
                if mode == TunnelMode.dnsOnly.rawValue {
                    self.lastRequestedRouteName = self.settings.dnsProvider.displayName
                    self.lastRequestedProtocol = .automatic
                } else {
                    self.lastRequestedRouteName = self.activeRouteTitle
                    let protoRaw = (rawConfig["protocol"] as? String) ?? ""
                    self.lastRequestedProtocol = VPNProtocol(rawValue: protoRaw) ?? self.settings.preferredProtocol
                }
                self.applySystemVPNStatus(manager.connection.status, connectedDate: manager.connection.connectedDate)
            }
        }
    }

    private func applySystemVPNStatus(_ status: NEVPNStatus, connectedDate: Date?) {
        switch status {
        case .connected:
            isSwitchingTunnel = false
            state = .connected(
                since: connectedDate ?? Date(),
                routeName: lastRequestedRouteName,
                protocolUsed: lastRequestedProtocol,
                simulated: false
            )
        case .connecting, .reasserting:
            let message = status == .reasserting
                ? "Reconnecting…"
                : "Connecting via \(lastRequestedProtocol.displayName)…"
            state = .connecting(attempt: 1, protocolUsed: lastRequestedProtocol, message: message)
        case .disconnected, .disconnecting, .invalid:
            if isSwitchingTunnel {
                return
            }
            if status == .disconnected,
               let attemptAt = lastConnectAttemptAt,
               let snapshot = TunnelStatusStore.read(),
               snapshot.state == "error",
               let lastError = snapshot.lastError,
               !lastError.isEmpty,
               snapshot.updatedAt >= attemptAt.addingTimeInterval(-1) {
                state = .error(lastError)
                return
            }
            if case .error = state {
                return
            }
            state = .disconnected
        @unknown default:
            break
        }
    }

    private func startSystemTunnel(
        routeName: String,
        chosenProtocol: VPNProtocol,
        host: String,
        rawCustomConfig: String? = nil,
        exitCountry: String = "",
        useTor: Bool = false,
        isCustomProfile: Bool = false
    ) {
        let bundleID = Self.tunnelBundleIdentifier
        switchGeneration += 1
        let generation = switchGeneration
        lastConnectAttemptAt = Date()
        lastRequestedRouteName = routeName
        lastRequestedProtocol = chosenProtocol
        state = .connecting(attempt: 1, protocolUsed: chosenProtocol, message: "Configuring tunnel…")
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            Task { @MainActor in
                guard let self, generation == self.switchGeneration else { return }
                if let error {
                    self.state = .error(error.localizedDescription)
                    return
                }
                let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
                }) ?? NETunnelProviderManager()
                self.activeManager = manager

                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = bundleID
                proto.serverAddress = host
                proto.providerConfiguration = [
                    "tunnelMode": self.settings.tunnelMode.rawValue,
                    "protocol": chosenProtocol.rawValue,
                    "routingProfile": self.settings.routingProfile.rawValue,
                    "killSwitch": self.settings.killSwitch,
                    "postQuantum": self.settings.postQuantum,
                    "trafficPadding": self.effectiveTrafficPadding,
                    "multiHop": self.effectiveMultiHop,
                    "blockAds": self.settings.blockAds,
                    "blockTrackers": self.settings.blockTrackers,
                    "tlsFragmentation": self.settings.tlsFragmentation,
                    "splitMode": self.settings.splitMode.rawValue,
                    "customRules": self.settings.customRules,
                    "bypassLAN": self.settings.lanBypass,
                    "dnsServer": self.settings.dnsProvider.endpoint,
                    "remoteAddress": host,
                    "rawCustomConfig": rawCustomConfig ?? "",
                    "exitCountry": exitCountry,
                    "useTor": useTor,
                    "isCustomProfile": isCustomProfile,
                    "cloudflareTermsAccepted": self.settings.hasAcceptedCloudflareTerms
                ]
                proto.disconnectOnSleep = false
                proto.includeAllNetworks = (self.settings.tunnelMode == .fullTunnel) && self.settings.killSwitch && !useTor && exitCountry.isEmpty
                proto.enforceRoutes = (self.settings.tunnelMode == .fullTunnel) && !proto.includeAllNetworks
                proto.excludeLocalNetworks = self.settings.lanBypass

                manager.protocolConfiguration = proto
                manager.localizedDescription = "One VPN"
                manager.isEnabled = true

                let wasActive = manager.connection.status != .disconnected && manager.connection.status != .invalid
                if wasActive {
                    self.isSwitchingTunnel = true
                }

                manager.saveToPreferences { saveError in
                    Task { @MainActor in
                        guard generation == self.switchGeneration else { return }
                        if let saveError {
                            self.isSwitchingTunnel = false
                            self.state = .error(saveError.localizedDescription)
                            return
                        }
                        // Apple requires loadFromPreferences after the first save before starting the tunnel.
                        manager.loadFromPreferences { reloadError in
                            Task { @MainActor in
                                guard generation == self.switchGeneration else { return }
                                if let reloadError {
                                    self.isSwitchingTunnel = false
                                    self.state = .error(reloadError.localizedDescription)
                                    return
                                }
                                let startNow: () -> Void = {
                                    guard generation == self.switchGeneration else { return }
                                    do {
                                        try manager.connection.startVPNTunnel()
                                        let status = manager.connection.status
                                        if status != .disconnected && status != .invalid {
                                            self.applySystemVPNStatus(
                                                status,
                                                connectedDate: manager.connection.connectedDate
                                            )
                                        }
                                    } catch {
                                        self.isSwitchingTunnel = false
                                        self.state = .error(error.localizedDescription)
                                    }
                                }
                                if manager.connection.status != .disconnected && manager.connection.status != .invalid {
                                    self.isSwitchingTunnel = true
                                    manager.connection.stopVPNTunnel()
                                    Task { @MainActor in
                                        for _ in 0..<40 {
                                            if generation != self.switchGeneration {
                                                return
                                            }
                                            let current = manager.connection.status
                                            if current == .disconnected || current == .invalid {
                                                break
                                            }
                                            try? await Task.sleep(for: .milliseconds(100))
                                        }
                                        guard generation == self.switchGeneration else { return }
                                        self.isSwitchingTunnel = false
                                        startNow()
                                    }
                                } else {
                                    self.isSwitchingTunnel = false
                                    startNow()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
