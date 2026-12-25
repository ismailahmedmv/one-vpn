package app.onevpn.vpn

import app.onevpn.data.RoutingRules
import app.onevpn.model.DNSProvider
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import java.util.concurrent.atomic.AtomicBoolean

data class TunnelCoreConfig(
    val tunnelMode: TunnelMode,
    val routingProfile: RoutingProfile,
    val protocol: VPNProtocol,
    val endpointHost: String,
    val endpointPort: Int,
    val dnsProvider: DNSProvider,
    val killSwitch: Boolean,
    val postQuantum: Boolean,
    val effectiveTrafficPadding: Boolean,
    val effectiveMultiHop: Boolean,
    val tlsFragmentation: Boolean,
    val blockAds: Boolean,
    val blockTrackers: Boolean,
    val regionalDirectBypass: Boolean,
    val lanBypass: Boolean,
    val rawCustomConfig: String?,
    val tunFd: Int,
)

/**
 * Clean non-GPL engine boundary for future prebuilt `.aar` packet-tunnel cores
 * (`Arti` MIT/Apache-2.0, `MASQUE`, `Xray-core` MPL-2.0, `Hysteria 2` MIT,
 * `wireguard-go` MIT) that consume the TUN file descriptor from [OneVpnService].
 */
interface TunnelCoreAdapter {
    val engineName: String
    val forwardsPackets: Boolean
    fun start(config: TunnelCoreConfig, rules: RoutingRules): Result<Unit>
    fun stop()
    fun isRunning(): Boolean
}

/**
 * Lightweight local adapter used until prebuilt native `.aar` transport cores
 * are bundled. Keeps the TUN session lifecycle, DNS protection, split-tunneling
 * rules, and Quick Settings state deterministic with zero GPL dependencies.
 */
class LocalFallbackTunnelAdapter : TunnelCoreAdapter {
    private val running = AtomicBoolean(false)

    @Volatile
    var lastConfig: TunnelCoreConfig? = null
        private set

    override val engineName: String = "onevpn-local-adapter"
    override val forwardsPackets: Boolean = false

    override fun start(config: TunnelCoreConfig, rules: RoutingRules): Result<Unit> {
        lastConfig = config
        running.set(true)
        return Result.success(Unit)
    }

    override fun stop() {
        running.set(false)
    }

    override fun isRunning(): Boolean = running.get()
}
