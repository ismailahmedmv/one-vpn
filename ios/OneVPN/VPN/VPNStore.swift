import Foundation
import NetworkExtension
import Observation

@MainActor
@Observable
final class VPNStore {
    let settings: AppSettings
    let catalog: ServerCatalog
    let routingRules: RoutingRules

    private(set) var state: ConnectionState = .disconnected
    private var connectTask: Task<Void, Never>?

    init(settings: AppSettings, catalog: ServerCatalog, routingRules: RoutingRules) {
        self.settings = settings
        self.catalog = catalog
        self.routingRules = routingRules
    }

    var activeRouteTitle: String {
        if let profile = settings.customProfiles.first(where: { $0.id == settings.selectedRouteId }) {
            return settings.multiHop ? "Multi-Hop · \(profile.name)" : profile.name
        }
        let node = catalog.route(withID: settings.selectedRouteId) ?? catalog.servers.first
        let name = node?.name ?? "Automatic"
        return settings.multiHop ? "Multi-Hop · \(name)" : name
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

    enum ArmedMode: String, CaseIterable, Identifiable {
        case dnsOnly
        case fullSpeed
        case fullMask

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .dnsOnly: "DNS Only"
            case .fullSpeed: "Full Speed"
            case .fullMask: "Full Mask"
            }
        }

        var symbolName: String {
            switch self {
            case .dnsOnly: "lock.icloud"
            case .fullSpeed: "bolt.fill"
            case .fullMask: "shield.lefthalf.filled"
            }
        }
    }

    var armedMode: ArmedMode {
        if settings.tunnelMode == .dnsOnly {
            return .dnsOnly
        }
        return settings.routingProfile == .fullMask ? .fullMask : .fullSpeed
    }

    var isActive: Bool {
        switch state {
        case .connecting, .connected: true
        case .disconnected, .error: false
        }
    }

    func selectArmedMode(_ mode: ArmedMode) {
        switch mode {
        case .dnsOnly:
            settings.tunnelMode = .dnsOnly
        case .fullSpeed:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullSpeed
        case .fullMask:
            settings.tunnelMode = .fullTunnel
            settings.routingProfile = .fullMask
        }
        if isActive {
            connect()
        }
    }

    var activeStopIndex: Int {
        switch state {
        case .disconnected, .error:
            return 0
        case .connecting, .connected:
            return settings.tunnelMode == .dnsOnly ? 1 : 2
        }
    }

    func selectMasterStop(_ index: Int) {
        switch index {
        case 0:
            disconnect()
        case 1:
            settings.tunnelMode = .dnsOnly
            connect()
        default:
            settings.tunnelMode = .fullTunnel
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
            #if targetEnvironment(simulator)
            connectTask = Task {
                state = .connecting(attempt: 1, protocolUsed: .automatic, message: "Starting \(settings.dnsProvider.displayName)…")
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                state = .connected(since: Date(), routeName: settings.dnsProvider.displayName, protocolUsed: .automatic, simulated: true)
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
        connectTask = Task {
            let maxAttempts = simulateFullMaskFailover ? min(3, ladder.count) : 1
            for index in 0..<maxAttempts {
                let candidate = ladder[index]
                let stepMessage = index == 0
                    ? "Connecting via \(candidate.displayName)…"
                    : "Filtered · Trying \(candidate.displayName)…"
                state = .connecting(attempt: index + 1, protocolUsed: candidate, message: stepMessage)
                try? await Task.sleep(for: .milliseconds(simulateFullMaskFailover ? 700 : 650))
                guard !Task.isCancelled else { return }
            }
            let winner = ladder[max(0, maxAttempts - 1)]
            state = .connected(since: Date(), routeName: routeName, protocolUsed: winner, simulated: true)
        }
        #else
        let chosen = ladder.first ?? .torWebTunnel
        let host = customProfile?.host ?? selectedNode?.endpointHint ?? "198.51.100.1"
        startDeviceTunnel(routeName: routeName, chosenProtocol: chosen, host: host)
        #endif
    }

    func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        #if !targetEnvironment(simulator)
        NETunnelProviderManager.loadAllFromPreferences { managers, _ in
            managers?.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == "app.onevpn.tunnel"
            })?.connection.stopVPNTunnel()
        }
        #endif
        state = .disconnected
    }

    #if !targetEnvironment(simulator)
    private func startDeviceTunnel(routeName: String, chosenProtocol: VPNProtocol, host: String) {
        state = .connecting(attempt: 1, protocolUsed: chosenProtocol, message: "Configuring tunnel…")
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.state = .error(error.localizedDescription)
                    return
                }
                let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == "app.onevpn.tunnel"
                }) ?? NETunnelProviderManager()

                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = "app.onevpn.tunnel"
                proto.serverAddress = host
                proto.providerConfiguration = [
                    "tunnelMode": self.settings.tunnelMode.rawValue,
                    "protocol": chosenProtocol.rawValue,
                    "routingProfile": self.settings.routingProfile.rawValue,
                    "killSwitch": self.settings.killSwitch,
                    "postQuantum": self.settings.postQuantum,
                    "trafficPadding": self.settings.trafficPadding,
                    "multiHop": self.settings.multiHop,
                    "tlsFragmentation": self.settings.tlsFragmentation,
                    "splitMode": self.settings.splitMode.rawValue,
                    "bypassLAN": self.settings.lanBypass,
                    "dnsServer": self.settings.dnsProvider.endpoint,
                    "remoteAddress": host
                ]
                proto.disconnectOnSleep = false
                proto.includeAllNetworks = self.settings.killSwitch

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
    #endif
}
