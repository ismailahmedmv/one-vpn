import Foundation
import Observation

struct BootstrapCatalog: Codable {
    let schemaVersion: Int
    let zeroServerCost: Bool?
    let bootstrapPlaceholder: Bool?
    let tactics: BootstrapTactics
    let servers: [ServerNode]
}

struct BootstrapTactics: Codable {
    let handshakeTimeoutMs: Int
    let staggerDelayMs: Int
    let tlsFragment: Bool
    let replayLastKnownGood: Bool
    let autoHotSwapOnNetworkChange: Bool?
    let fullMaskFailoverOrder: [String]
    let fullSpeedFailoverOrder: [String]
}

@MainActor
@Observable
final class ServerCatalog {
    private(set) var servers: [ServerNode] = []
    private(set) var tactics: BootstrapTactics?

    init(bundle: Bundle = .main) {
        load(from: bundle)
    }

    func load(from bundle: Bundle) {
        guard let url = bundle.url(forResource: "free-bootstrap-catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(BootstrapCatalog.self, from: data) else {
            return
        }
        servers = decoded.servers
        tactics = decoded.tactics
    }

    func route(withID id: String) -> ServerNode? {
        servers.first { $0.id == id }
    }

    func failoverSequence(for server: ServerNode?, profile: RoutingProfile, preferred: VPNProtocol) -> [VPNProtocol] {
        if preferred != .automatic {
            return [preferred]
        }
        let defaultOrder = VPNProtocol.failoverOrder(profile: profile)
        guard let server else { return defaultOrder }
        let supported = Set(server.protocols.compactMap(VPNProtocol.init(rawValue:)))
        let filtered = defaultOrder.filter { supported.contains($0) }
        return filtered.isEmpty ? defaultOrder : filtered
    }
}
