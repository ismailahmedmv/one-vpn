#if canImport(OneVPNCore)
import Foundation
import NetworkExtension
import OneVPNCore

/// Bridges `NEPacketTunnelFlow` to the gomobile-generated `OneVPNCore`
/// Cloudflare WARP MASQUE engine (MIT-licensed `Diniboy1123/usque`).
final class PacketFlowBridge: NSObject, OnevpncorePacketBridgeProtocol {
    private let packetFlow: NEPacketTunnelFlow
    private let queue = DispatchQueue(label: "app.onevpn.tunnel.bridge")
    private var bufferedPackets: [Data] = []
    private let semaphore = DispatchSemaphore(value: 0)
    private var isStopped = false

    init(packetFlow: NEPacketTunnelFlow) {
        self.packetFlow = packetFlow
        super.init()
    }

    func stop() {
        queue.sync {
            isStopped = true
            bufferedPackets.removeAll()
        }
        semaphore.signal()
    }

    func readPacket(_ error: NSErrorPointer) -> Data? {
        while true {
            var next: Data?
            var stopped = false
            queue.sync {
                stopped = isStopped
                if !bufferedPackets.isEmpty {
                    next = bufferedPackets.removeFirst()
                }
            }
            if let next {
                return next
            }
            if stopped {
                if let error {
                    error.pointee = NSError(
                        domain: "app.onevpn.tunnel",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Tunnel stopped"]
                    )
                }
                return nil
            }

            packetFlow.readPackets { [weak self] packets, _ in
                guard let self else { return }
                self.queue.sync {
                    if !self.isStopped {
                        self.bufferedPackets.append(contentsOf: packets)
                    }
                }
                self.semaphore.signal()
            }
            semaphore.wait()
        }
    }

    func writePacket(_ pkt: Data?) throws {
        guard let pkt, !pkt.isEmpty else { return }
        let version = pkt[pkt.startIndex] >> 4
        let proto = (version == 6 ? AF_INET6 : AF_INET) as NSNumber
        packetFlow.writePackets([pkt], withProtocols: [proto])
    }
}

struct UsqueTunnelInfo {
    let ipv4: String
    let ipv6: String
    let endpointV4: String
    let endpointH2V4: String
}

/// Real packet-forwarding `TunnelCoreAdapter` powered by Cloudflare WARP MASQUE.
final class UsqueMasqueTunnelAdapter: TunnelCoreAdapter {
    private let configPath: String
    private let bridge: PacketFlowBridge
    private let lock = NSLock()
    private var tunnel: OnevpncoreMasqueTunnel?

    let engineName = "usque-masque"
    let licenseName = "MIT"
    let forwardsPackets = true

    init(configPath: String, packetFlow: NEPacketTunnelFlow) {
        self.configPath = configPath
        self.bridge = PacketFlowBridge(packetFlow: packetFlow)
    }

    var isRunning: Bool {
        lock.lock()
        let active = tunnel
        lock.unlock()
        return active?.isRunning() ?? false
    }

    func start(with config: TunnelCoreConfig) throws {
        stop()
        let useHTTP2 = (config.routingProfile == "full-mask")
        var err: NSError?
        guard let created = OnevpncoreStartMasqueBridge(
            configPath,
            bridge,
            useHTTP2,
            config.postQuantum,
            1280,
            &err
        ) else {
            throw err ?? NSError(
                domain: "app.onevpn.tunnel",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to start MASQUE tunnel."]
            )
        }
        lock.lock()
        tunnel = created
        lock.unlock()
    }

    func stop() {
        bridge.stop()
        lock.lock()
        let active = tunnel
        tunnel = nil
        lock.unlock()
        active?.stop()
    }

    static func ensureRegistered(configPath: String, deviceName: String = "One VPN iOS") throws -> UsqueTunnelInfo {
        var err: NSError?
        guard let info = OnevpncoreEnsureRegistered(configPath, deviceName, &err) else {
            throw err ?? NSError(
                domain: "app.onevpn.tunnel",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Unable to register WARP device."]
            )
        }
        return UsqueTunnelInfo(
            ipv4: info.ipv4.isEmpty ? "172.16.0.2" : info.ipv4,
            ipv6: info.ipv6,
            endpointV4: info.endpointV4,
            endpointH2V4: info.endpointH2V4
        )
    }
}
#endif
