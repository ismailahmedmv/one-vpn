package app.onevpn.vpn

import app.onevpn.data.RoutingRules
import java.lang.reflect.Method
import java.util.concurrent.atomic.AtomicBoolean

data class WireGuardTunnelInfo(
    val ipv4: String,
    val ipv6: String,
    val dns: String,
    val endpointHost: String,
    val mtu: Int,
)

/**
 * Reflection bridge around the gomobile-generated `onevpncore.Onevpncore`
 * MIT-licensed `wireguard-go` bindings for BYO `.conf` / QR profiles.
 */
class WireGuardTunnelAdapter(
    private val rawConfig: String,
    private val detachedFdProvider: () -> Int,
) : TunnelCoreAdapter {
    private val running = AtomicBoolean(false)

    @Volatile
    private var tunnelInstance: Any? = null

    override val engineName: String = "wireguard-go"
    override val forwardsPackets: Boolean get() = isAvailable()

    override fun start(config: TunnelCoreConfig, rules: RoutingRules): Result<Unit> {
        stop()
        return runCatching {
            val bridgeClass = loadBridgeClass()
                ?: throw IllegalStateException("OneVPNCore engine (onevpn-core.aar) is not bundled.")
            val fd = detachedFdProvider()
            if (fd < 0) {
                throw IllegalStateException("Invalid detached TUN file descriptor.")
            }
            val handle = runCatching {
                val startEx: Method = bridgeClass.getMethod(
                    "startWireGuardFdEx",
                    String::class.java,
                    Long::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                )
                startEx.invoke(
                    null,
                    rawConfig,
                    fd.toLong(),
                    config.effectiveTrafficPadding,
                    config.blockAds,
                    config.blockTrackers,
                )
            }.getOrElse { error ->
                // The engine has already closed the descriptor if the start itself failed.
                if (error !is NoSuchMethodException) throw error
                val startMethod: Method = bridgeClass.getMethod(
                    "startWireGuardFd",
                    String::class.java,
                    Long::class.javaPrimitiveType,
                )
                startMethod.invoke(null, rawConfig, fd.toLong())
            } ?: throw IllegalStateException("wireguard-go StartWireGuardFd returned null.")
            tunnelInstance = handle
            running.set(true)
        }.onFailure {
            running.set(false)
            tunnelInstance = null
        }
    }

    override fun stop() {
        val handle = tunnelInstance
        tunnelInstance = null
        running.set(false)
        if (handle != null) {
            runCatching {
                handle.javaClass.getMethod("stop").invoke(handle)
            }
        }
    }

    override fun isRunning(): Boolean {
        val handle = tunnelInstance ?: return false
        return runCatching {
            (handle.javaClass.getMethod("isRunning").invoke(handle) as? Boolean) ?: running.get()
        }.getOrDefault(false)
    }

    companion object {
        private const val BRIDGE_CLASS_NAME = "onevpncore.Onevpncore"

        private fun loadBridgeClass(): Class<*>? =
            runCatching { Class.forName(BRIDGE_CLASS_NAME) }.getOrNull()

        fun isAvailable(): Boolean = loadBridgeClass() != null

        fun parseConfig(rawConfig: String): Result<WireGuardTunnelInfo> =
            runCatching {
                val bridgeClass = loadBridgeClass()
                    ?: throw IllegalStateException("OneVPNCore engine (onevpn-core.aar) is not bundled.")
                val method = bridgeClass.getMethod("parseWireGuardConfig", String::class.java)
                val info = method.invoke(null, rawConfig)
                    ?: throw IllegalStateException("Unable to parse WireGuard config.")
                val cls = info.javaClass
                WireGuardTunnelInfo(
                    ipv4 = (cls.getMethod("getIPv4").invoke(info) as? String).orEmpty().ifBlank { "10.8.0.2" },
                    ipv6 = (cls.getMethod("getIPv6").invoke(info) as? String).orEmpty(),
                    dns = (cls.getMethod("getDNS").invoke(info) as? String).orEmpty(),
                    endpointHost = (cls.getMethod("getEndpointHost").invoke(info) as? String).orEmpty(),
                    mtu = ((cls.getMethod("getMTU").invoke(info) as? Number)?.toInt() ?: 1280).coerceIn(1280, 1500),
                )
            }
    }
}
