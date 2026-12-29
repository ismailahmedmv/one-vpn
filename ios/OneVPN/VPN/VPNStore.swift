import Foundation
@preconcurrency import NetworkExtension
import Observation
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
@Observable
final class VPNStore {
    let settings: AppSettings
    let catalog: ServerCatalog
    let routingRules: RoutingRules

    private(set) var state: ConnectionState = .disconnected
    /// True while the app must show Cloudflare's terms before it can connect.
    private(set) var isAskingForCloudflareTerms = false
    @ObservationIgnored private var stopWaitingForTerms: MasterStop?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var switchGeneration: Int = 0
    @ObservationIgnored private var isSwitchingTunnel = false
    @ObservationIgnored private var lastConnectAttemptAt: Date?
    #if !targetEnvironment(simulator)
    @ObservationIgnored private nonisolated(unsafe) var statusObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var lastRequestedRouteName: String = "Automatic"
    @ObservationIgnored private var lastRequestedProtocol: VPNProtocol = .automatic
    @ObservationIgnored private var activeManager: NETunnelProviderManager?
    #endif
    #if canImport(ActivityKit)
    private var liveActivity: Activity<OneVPNActivityAttributes>?
    #endif

    init(settings: AppSettings, catalog: ServerCatalog, routingRules: RoutingRules) {
        self.settings = settings
        self.catalog = catalog
        self.routingRules = routingRules
        #if !targetEnvironment(simulator)
        setupStatusObserver()
        syncExistingManagerStatus()
        #endif
    }

    #if !targetEnvironment(simulator)
    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }
    #endif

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
            case .off: "Off"
            case .dnsOnly: "Safe DNS"
            case .fullSpeed: "Fast"
            case .fullMask: "Private"
            }
        }

        var displayName: String {
            switch self {
            case .off: "Off"
            case .dnsOnly: "Safe DNS"
            case .fullSpeed: "Fast"
            case .fullMask: "Private"
            }
        }

        /// One plain sentence on what the mode does.
        var hint: String {
            switch self {
            case .off: "Not protected."
            case .dnsOnly: "Hides which sites you look up. Doesn't hide your IP."
            case .fullSpeed: "Encrypts everything. Best speed."
            case .fullMask: "Also hides your location. Slower."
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
            #if targetEnvironment(simulator)
            connectTask = Task {
                let providerName = settings.dnsProvider.displayName
                let startingMessage = "Starting \(providerName)…"
                state = .connecting(attempt: 1, protocolUsed: .automatic, message: startingMessage)
                updateLiveActivity(routeName: providerName, statusText: startingMessage, isConnected: false, startedAt: nil)
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                let now = Date()
                state = .connected(since: now, routeName: providerName, protocolUsed: .automatic, simulated: true)
                updateLiveActivity(routeName: providerName, statusText: "Encrypted DoH", isConnected: true, startedAt: now)
            }
            return
            #else
            startDeviceTunnel(routeName: settings.dnsProvider.displayName, chosenProtocol: .automatic, host: "1.1.1.2")
            return
            #endif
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

        #if targetEnvironment(simulator)
        let steps = ladder.isEmpty ? [VPNProtocol.masque] : ladder
        connectTask = Task {
            let maxAttempts = simulateFullMaskFailover ? min(3, steps.count) : 1
            for index in 0..<maxAttempts {
                let candidate = steps[index]
                let stepMessage = index == 0
                    ? "Connecting via \(candidate.displayName)…"
                    : "Filtered · Trying \(candidate.displayName)…"
                state = .connecting(attempt: index + 1, protocolUsed: candidate, message: stepMessage)
                updateLiveActivity(routeName: routeName, statusText: stepMessage, isConnected: false, startedAt: nil)
                try? await Task.sleep(for: .milliseconds(simulateFullMaskFailover ? 700 : 650))
                guard !Task.isCancelled else { return }
            }
            let winner = steps[max(0, maxAttempts - 1)]
            let now = Date()
            state = .connected(since: now, routeName: routeName, protocolUsed: winner, simulated: true)
            updateLiveActivity(routeName: routeName, statusText: winner.displayName, isConnected: true, startedAt: now)
        }
        #else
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
        startDeviceTunnel(
            routeName: routeName,
            chosenProtocol: chosen,
            host: host,
            rawCustomConfig: customRaw,
            exitCountry: exitCountry,
            useTor: useTor,
            isCustomProfile: customProfile != nil
        )
        #endif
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
        // Full Mask on Automatic uses embedded Arti Tor multi-hop instead of local
        // Cloudflare WARP Anycast so the user's real country/region IP is masked.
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
        #if !targetEnvironment(simulator)
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
            Task { @MainActor in
                guard let self, generation == self.switchGeneration else { return }
                managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == "app.onevpn.tunnel"
                })?.connection.stopVPNTunnel()
            }
        }
        #endif
        state = .disconnected
        endLiveActivity()
    }

    private func updateLiveActivity(routeName: String, statusText: String, isConnected: Bool, startedAt: Date?) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let contentState = OneVPNActivityAttributes.ContentState(
            modeLabel: currentStop.displayName,
            routeName: routeName,
            statusText: statusText,
            isConnected: isConnected,
            isDnsOnly: currentStop == .dnsOnly,
            isFullSpeed: currentStop == .fullSpeed,
            startedAt: startedAt
        )
        let content = ActivityContent(state: contentState, staleDate: nil)
        if let existing = liveActivity {
            Task { await existing.update(content) }
        } else {
            do {
                liveActivity = try Activity.request(
                    attributes: OneVPNActivityAttributes(appName: "One VPN"),
                    content: content,
                    pushType: nil
                )
            } catch {
                liveActivity = nil
            }
        }
        #endif
    }

    private func endLiveActivity() {
        #if canImport(ActivityKit)
        guard let existing = liveActivity else { return }
        liveActivity = nil
        Task { await existing.end(nil, dismissalPolicy: .immediate) }
        #endif
    }

    #if !targetEnvironment(simulator)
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
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, _ in
            Task { @MainActor in
                guard let self else { return }
                guard let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == "app.onevpn.tunnel"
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
            let since = connectedDate ?? Date()
            state = .connected(
                since: since,
                routeName: lastRequestedRouteName,
                protocolUsed: lastRequestedProtocol,
                simulated: false
            )
            updateLiveActivity(
                routeName: lastRequestedRouteName,
                statusText: settings.tunnelMode == .dnsOnly ? "Encrypted DoH" : lastRequestedProtocol.displayName,
                isConnected: true,
                startedAt: since
            )
        case .connecting, .reasserting:
            let message = status == .reasserting
                ? "Reconnecting…"
                : "Connecting via \(lastRequestedProtocol.displayName)…"
            state = .connecting(attempt: 1, protocolUsed: lastRequestedProtocol, message: message)
            updateLiveActivity(
                routeName: lastRequestedRouteName,
                statusText: message,
                isConnected: false,
                startedAt: nil
            )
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
                endLiveActivity()
                return
            }
            if case .error = state {
                return
            }
            state = .disconnected
            endLiveActivity()
        @unknown default:
            break
        }
    }

    private func startDeviceTunnel(
        routeName: String,
        chosenProtocol: VPNProtocol,
        host: String,
        rawCustomConfig: String? = nil,
        exitCountry: String = "",
        useTor: Bool = false,
        isCustomProfile: Bool = false
    ) {
        switchGeneration += 1
        let generation = switchGeneration
        lastConnectAttemptAt = Date()
        lastRequestedRouteName = routeName
        lastRequestedProtocol = chosenProtocol
        state = .connecting(attempt: 1, protocolUsed: chosenProtocol, message: "Configuring tunnel…")
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            Task { @MainActor [weak self] in
                guard let self, generation == self.switchGeneration else { return }
                if let error {
                    self.isSwitchingTunnel = false
                    self.state = .error(error.localizedDescription)
                    return
                }
                let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == "app.onevpn.tunnel"
                }) ?? NETunnelProviderManager()
                self.activeManager = manager
                if manager.connection.status != .disconnected && manager.connection.status != .invalid {
                    self.isSwitchingTunnel = true
                }

                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = "app.onevpn.tunnel"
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
                // Disable includeAllNetworks on Tor routes so Arti's tokio sockets
                // can refresh guard/directory circuits over the physical interface while
                // 0.0.0.0/0 + ::/0 still routes all user traffic through Tor.
                proto.includeAllNetworks = (self.settings.tunnelMode == .fullTunnel && self.settings.killSwitch && !useTor && exitCountry.isEmpty)
                proto.enforceRoutes = (self.settings.tunnelMode == .fullTunnel) && !proto.includeAllNetworks
                proto.excludeLocalNetworks = self.settings.lanBypass
                #if os(iOS)
                proto.excludeAPNs = true
                proto.excludeCellularServices = true
                #endif

                manager.protocolConfiguration = proto
                manager.localizedDescription = "One VPN"
                manager.isEnabled = true

                manager.saveToPreferences { [weak self] saveError in
                    Task { @MainActor [weak self] in
                        guard let self, generation == self.switchGeneration else { return }
                        if let saveError {
                            self.isSwitchingTunnel = false
                            self.state = .error(saveError.localizedDescription)
                            return
                        }
                        // Apple requires loadFromPreferences after the first save before starting the tunnel.
                        manager.loadFromPreferences { [weak self] reloadError in
                            Task { @MainActor [weak self] in
                                guard let self, generation == self.switchGeneration else { return }
                                if let reloadError {
                                    self.isSwitchingTunnel = false
                                    self.state = .error(reloadError.localizedDescription)
                                    return
                                }
                                let startNow: @MainActor () -> Void = {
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
    #endif
}
