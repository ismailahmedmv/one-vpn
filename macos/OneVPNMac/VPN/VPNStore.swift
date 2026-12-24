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
    private var connectTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        catalog: ServerCatalog,
        routingRules: RoutingRules,
        useSystemTunnel: Bool? = nil
    ) {
        self.settings = settings
        self.catalog = catalog
        self.routingRules = routingRules
        if let useSystemTunnel {
            self.useSystemTunnel = useSystemTunnel
        } else {
            #if DEBUG
            self.useSystemTunnel = false
            #else
            self.useSystemTunnel = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            #endif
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
            return effectiveMultiHop ? "Multi-Hop · \(profile.name)" : profile.name
        }
        let node = catalog.route(withID: settings.selectedRouteId) ?? catalog.servers.first
        let name = node?.name ?? "Automatic"
        return effectiveMultiHop ? "Multi-Hop · \(name)" : name
    }

    var activeRouteSubtitle: String {
        if let profile = settings.customProfiles.first(where: { $0.id == settings.selectedRouteId }) {
            return "\(profile.vpnProtocol.displayName) · Custom profile"
        }
        guard let node = catalog.route(withID: settings.selectedRouteId) ?? catalog.servers.first else {
            return "Zero-server free · Full Speed / Full Mask"
        }
        return node.city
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
            case .dnsOnly: return "DNS"
            case .fullSpeed: return "Speed"
            case .fullMask: return "Mask"
            }
        }

        var displayName: String {
            switch self {
            case .off: return "Off"
            case .dnsOnly: return "DNS Only"
            case .fullSpeed: return "Full Speed"
            case .fullMask: return "Full Mask"
            }
        }

        var symbolName: String {
            switch self {
            case .off: return "power"
            case .dnsOnly: return "lock.icloud.fill"
            case .fullSpeed: return "bolt.fill"
            case .fullMask: return "shield.lefthalf.filled"
            }
        }
    }

    var currentStop: MasterStop {
        switch state {
        case .disconnected, .error:
            return .off
        case .connecting, .connected:
            if settings.tunnelMode == .dnsOnly {
                return .dnsOnly
            }
            return settings.routingProfile == .fullMask ? .fullMask : .fullSpeed
        }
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
            return "Standby"
        case .connecting:
            return "Connecting…"
        case .connected:
            switch currentStop {
            case .dnsOnly: return "DNS Protected"
            case .fullSpeed: return "Full Speed"
            case .fullMask: return "Full Mask"
            case .off: return "Standby"
            }
        case .error:
            return "Connection Error"
        }
    }

    var statusSubtitle: String {
        switch state {
        case .disconnected:
            return "Slide or click to lock into any of the 4 modes"
        case .connecting(_, _, let message):
            return message
        case .connected(_, let routeName, let proto, let simulated):
            let base = currentStop == .dnsOnly
                ? "\(routeName) · Encrypted DoH"
                : "\(routeName) · \(proto.displayName)"
            return simulated ? "\(base) (Preview)" : base
        case .error(let message):
            return message
        }
    }

    var stopHintText: String {
        switch currentStop {
        case .off:
            return "Off · All traffic uses your normal Mac network"
        case .dnsOnly:
            return "DNS Only · Encrypted \(settings.dnsProvider.shortLabel) queries only"
        case .fullSpeed:
            return "Full Speed · Fastest direct encrypted tunnel"
        case .fullMask:
            return "Full Mask · Obfuscated transport, automatic traffic padding & regional direct rules"
        }
    }

    func selectMasterStop(_ stop: MasterStop) {
        switch stop {
        case .off:
            disconnect()
        case .dnsOnly:
            settings.tunnelMode = .dnsOnly
            connect()
        case .fullSpeed:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullSpeed
            connect()
        case .fullMask:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullMask
            connect()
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
            let firstCandidate = ladder.first ?? .masque
            state = .connecting(attempt: 1, protocolUsed: firstCandidate, message: "Connecting via \(firstCandidate.displayName)…")
            connectTask = Task {
                let maxAttempts = simulateFullMaskFailover ? min(3, ladder.count) : 1
                for index in 0..<maxAttempts {
                    let candidate = ladder[index]
                    let stepMessage = index == 0
                        ? "Connecting via \(candidate.displayName)…"
                        : "Restricted · Trying \(candidate.displayName)…"
                    state = .connecting(attempt: index + 1, protocolUsed: candidate, message: stepMessage)
                    try? await Task.sleep(for: .milliseconds(simulateFullMaskFailover ? 550 : 400))
                    guard !Task.isCancelled else { return }
                }
                let winner = ladder[max(0, maxAttempts - 1)]
                state = .connected(since: Date(), routeName: routeName, protocolUsed: winner, simulated: true)
            }
            return
        }

        let chosen = ladder.first ?? .torWebTunnel
        let host = customProfile?.host ?? selectedNode?.endpointHint ?? "198.51.100.1"
        startSystemTunnel(routeName: routeName, chosenProtocol: chosen, host: host)
    }

    func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        if useSystemTunnel {
            let bundleID = Self.tunnelBundleIdentifier
            NETunnelProviderManager.loadAllFromPreferences { managers, _ in
                managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
                })?.connection.stopVPNTunnel()
            }
        }
        state = .disconnected
    }

    private func startSystemTunnel(routeName: String, chosenProtocol: VPNProtocol, host: String) {
        let bundleID = Self.tunnelBundleIdentifier
        state = .connecting(attempt: 1, protocolUsed: chosenProtocol, message: "Configuring tunnel…")
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.state = .error(error.localizedDescription)
                    return
                }
                let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
                }) ?? NETunnelProviderManager()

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
                    "bypassLAN": self.settings.lanBypass,
                    "dnsServer": self.settings.dnsProvider.endpoint,
                    "remoteAddress": host
                ]
                proto.disconnectOnSleep = false
                proto.includeAllNetworks = (self.settings.tunnelMode == .fullTunnel) && self.settings.killSwitch
                proto.excludeLocalNetworks = self.settings.lanBypass

                manager.protocolConfiguration = proto
                manager.localizedDescription = "One VPN"
                manager.isEnabled = true

                manager.saveToPreferences { saveError in
                    Task { @MainActor in
                        if let saveError {
                            self.state = .error(saveError.localizedDescription)
                            return
                        }
                        do {
                            try manager.connection.startVPNTunnel()
                            self.state = .connected(
                                since: Date(),
                                routeName: routeName,
                                protocolUsed: chosenProtocol,
                                simulated: false
                            )
                        } catch {
                            self.state = .error(error.localizedDescription)
                        }
                    }
                }
            }
        }
    }
}
