package app.onevpn.vpn

import android.util.Log
import app.onevpn.data.RoutingRules
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.util.concurrent.atomic.AtomicBoolean

data class UsqueTunnelInfo(
    val ipv4: String,
    val ipv6: String,
    val endpointV4: String,
    val endpointH2V4: String,
)

/**
 * Reflection bridge around the gomobile-generated `onevpncore.Onevpncore`
 * binding (MIT-licensed `Diniboy1123/usque` Cloudflare WARP MASQUE engine).
 * Gracefully reports `isAvailable() == false` when `onevpn-core.aar` is not
 * bundled (for example in local offline unit-test runs).
 */
class UsqueMasqueTunnelAdapter(
    private val configPath: String,
    private val detachedFdProvider: () -> Int,
) : TunnelCoreAdapter {
    private val running = AtomicBoolean(false)

    @Volatile
    private var tunnelInstance: Any? = null

    override val engineName: String = "usque-masque"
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
            val useHttp2 = config.routingProfile.isFullMask
            val handle = runCatching {
                val startEx: Method = bridgeClass.getMethod(
                    "startMasqueFdEx",
                    String::class.java,
                    Long::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Long::class.javaPrimitiveType,
                )
                startEx.invoke(
                    null,
                    configPath,
                    fd.toLong(),
                    useHttp2,
                    config.postQuantum,
                    config.effectiveTrafficPadding,
                    config.blockAds,
                    config.blockTrackers,
                    1280L,
                )
            }.getOrElse {
                val startMethod: Method = bridgeClass.getMethod(
                    "startMasqueFd",
                    String::class.java,
                    Long::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                    Long::class.javaPrimitiveType,
                )
                startMethod.invoke(
                    null,
                    configPath,
                    fd.toLong(),
                    useHttp2,
                    config.postQuantum,
                    1280L,
                )
            } ?: throw IllegalStateException("usque StartMasqueFd returned null.")
            tunnelInstance = handle
            running.set(true)
        }.onFailure {
            Log.e(TAG, "startMasqueFd failed", it)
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
        private const val TAG = "UsqueMasque"
        private const val BRIDGE_CLASS_NAME = "onevpncore.Onevpncore"

        private fun loadBridgeClass(): Class<*>? =
            runCatching { Class.forName(BRIDGE_CLASS_NAME) }.getOrNull()

        fun isAvailable(): Boolean = loadBridgeClass() != null

        fun configureAndroidNet(dnsCsv: String) {
            runCatching {
                val bridgeClass = loadBridgeClass() ?: return
                bridgeClass.getMethod("configureAndroidNet", String::class.java)
                    .invoke(null, dnsCsv)
            }.onFailure {
                Log.w(TAG, "configureAndroidNet unavailable: ${it.message}")
            }
        }

        /** Fails for a device that is not registered yet when the user has not accepted Cloudflare's terms. */
        fun ensureRegistered(
            configPath: String,
            deviceName: String,
            termsAccepted: Boolean,
        ): Result<UsqueTunnelInfo> =
            runCatching {
                val bridgeClass = loadBridgeClass()
                    ?: throw IllegalStateException("OneVPNCore engine (onevpn-core.aar) is not bundled.")
                val method = bridgeClass.getMethod(
                    "ensureRegistered",
                    String::class.java,
                    String::class.java,
                    Boolean::class.javaPrimitiveType,
                )
                val info = try {
                    method.invoke(null, configPath, deviceName, termsAccepted)
                } catch (e: InvocationTargetException) {
                    // The cause holds the message to show.
                    throw e.targetException
                } ?: throw IllegalStateException("usque EnsureRegistered returned null.")
                val cls = info.javaClass
                UsqueTunnelInfo(
                    ipv4 = (cls.getMethod("getIPv4").invoke(info) as? String).orEmpty().ifBlank { "172.16.0.2" },
                    ipv6 = (cls.getMethod("getIPv6").invoke(info) as? String).orEmpty(),
                    endpointV4 = (cls.getMethod("getEndpointV4").invoke(info) as? String).orEmpty(),
                    endpointH2V4 = (cls.getMethod("getEndpointH2V4").invoke(info) as? String).orEmpty(),
                )
            }.onFailure {
                Log.e(TAG, "ensureRegistered failed", it)
            }
    }
}
