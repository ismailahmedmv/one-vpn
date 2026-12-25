#if canImport(OneVPNCore)
import Foundation
import NetworkExtension
import OneVPNCore

/// Bridges `NEPacketTunnelFlow` to the gomobile-generated `OneVPNCore`
/// Cloudflare WARP MASQUE engine (MIT-licensed `Diniboy1123/usque`).
final class PacketFlowBridge: NSObject, OnevpncorePacketBridgeProtocol {
    private let packetFlow: NEPacketTunnelFlow
    private let condition = NSCondition()
    private var bufferedPackets: [Data] = []
    private var readIndex = 0
    private var isReading = false
    private var isStopped = false

    init(packetFlow: NEPacketTunnelFlow) {
        self.packetFlow = packetFlow
        super.init()
    }

    func stop() {
        condition.lock()
        isStopped = true
        bufferedPackets.removeAll()
        readIndex = 0
        condition.broadcast()
        condition.unlock()
    }

    func readPacket() throws -> Data {
        while true {
            var shouldStartRead = false
            condition.lock()
            if readIndex < bufferedPackets.count {
                let next = bufferedPackets[readIndex]
                readIndex += 1
                if readIndex >= bufferedPackets.count {
                    bufferedPackets.removeAll(keepingCapacity: true)
                    readIndex = 0
                }
                condition.unlock()
                return next
            }
            if isStopped {
                condition.unlock()
                throw NSError(
                    domain: "app.onevpn.tunnel",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Tunnel stopped"]
                )
            }
            if !isReading {
                isReading = true
                shouldStartRead = true
            }
            condition.unlock()

            if shouldStartRead {
                packetFlow.readPackets { [weak self] packets, _ in
                    guard let self else { return }
                    self.condition.lock()
                    if !self.isStopped && !packets.isEmpty {
                        self.bufferedPackets.append(contentsOf: packets)
                    }
                    self.isReading = false
                    self.condition.broadcast()
                    self.condition.unlock()
                }
            }

            condition.lock()
            while readIndex >= bufferedPackets.count && !isStopped && isReading {
                condition.wait()
            }
            condition.unlock()
        }
    }

    func writePacket(_ pkt: Data?) throws {
        guard let pkt, pkt.count >= 1 else { return }
        condition.lock()
        let stopped = isStopped
        condition.unlock()
        guard !stopped else { return }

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
    private let packetFlow: NEPacketTunnelFlow
    private let lock = NSLock()
    private var bridge: PacketFlowBridge?
    private var tunnel: OnevpncoreMasqueTunnel?

    let engineName = "usque-masque"
    let licenseName = "MIT"
    let forwardsPackets = true

    init(configPath: String, packetFlow: NEPacketTunnelFlow) {
        self.configPath = configPath
        self.packetFlow = packetFlow
    }

    var isRunning: Bool {
        lock.lock()
        let active = tunnel
        lock.unlock()
        return active?.isRunning() ?? false
    }

    func start(with config: TunnelCoreConfig) throws {
        stop()
        let newBridge = PacketFlowBridge(packetFlow: packetFlow)
        lock.lock()
        bridge = newBridge
        lock.unlock()

        let useHTTP2 = (config.routingProfile == "full-mask")
        var err: NSError?
        guard let created = OnevpncoreStartMasqueBridgeEx(
            configPath,
            newBridge,
            useHTTP2,
            config.postQuantum,
            config.trafficPadding,
            config.blockAds,
            config.blockTrackers,
            1280,
            &err
        ) else {
            newBridge.stop()
            lock.lock()
            if bridge === newBridge {
                bridge = nil
            }
            lock.unlock()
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
        lock.lock()
        let activeBridge = bridge
        bridge = nil
        let activeTunnel = tunnel
        tunnel = nil
        lock.unlock()
        activeBridge?.stop()
        activeTunnel?.stop()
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
            ipv4: info.iPv4.isEmpty ? "172.16.0.2" : info.iPv4,
            ipv6: info.iPv6,
            endpointV4: info.endpointV4,
            endpointH2V4: info.endpointH2V4
        )
    }
}

struct WireGuardTunnelInfo {
    let ipv4: String
    let ipv6: String
    let dns: String
    let endpointHost: String
    let mtu: Int
}

/// Real packet-forwarding `TunnelCoreAdapter` powered by MIT-licensed `wireguard-go`
/// for imported WireGuard `.conf` / QR profiles.
final class WireGuardTunnelAdapter: TunnelCoreAdapter {
    private let rawConfig: String
    private let packetFlow: NEPacketTunnelFlow
    private let lock = NSLock()
    private var bridge: PacketFlowBridge?
    private var tunnel: OnevpncoreWireGuardTunnel?

    let engineName = "wireguard-go"
    let licenseName = "MIT"
    let forwardsPackets = true

    init(rawConfig: String, packetFlow: NEPacketTunnelFlow) {
        self.rawConfig = rawConfig
        self.packetFlow = packetFlow
    }

    var isRunning: Bool {
        lock.lock()
        let active = tunnel
        lock.unlock()
        return active?.isRunning() ?? false
    }

    func start(with config: TunnelCoreConfig) throws {
        stop()
        let newBridge = PacketFlowBridge(packetFlow: packetFlow)
        lock.lock()
        bridge = newBridge
        lock.unlock()

        var err: NSError?
        guard let created = OnevpncoreStartWireGuardBridgeEx(
            rawConfig,
            newBridge,
            config.trafficPadding,
            config.blockAds,
            config.blockTrackers,
            &err
        ) else {
            newBridge.stop()
            lock.lock()
            if bridge === newBridge {
                bridge = nil
            }
            lock.unlock()
            throw err ?? NSError(
                domain: "app.onevpn.tunnel",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Unable to start WireGuard tunnel."]
            )
        }
        lock.lock()
        tunnel = created
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let activeBridge = bridge
        bridge = nil
        let activeTunnel = tunnel
        tunnel = nil
        lock.unlock()
        activeBridge?.stop()
        activeTunnel?.stop()
    }

    static func parseConfig(_ rawConfig: String) throws -> WireGuardTunnelInfo {
        var err: NSError?
        guard let info = OnevpncoreParseWireGuardConfig(rawConfig, &err) else {
            throw err ?? NSError(
                domain: "app.onevpn.tunnel",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "Invalid WireGuard configuration."]
            )
        }
        return WireGuardTunnelInfo(
            ipv4: info.iPv4.isEmpty ? "10.8.0.2" : info.iPv4,
            ipv6: info.iPv6,
            dns: info.dns,
            endpointHost: info.endpointHost,
            mtu: max(1280, min(1500, Int(info.mtu)))
        )
    }
}
#endif
