package app.onevpn.vpn

import android.content.Context
import android.os.ParcelFileDescriptor
import app.onevpn.data.RoutingRules
import onevpncore.Onevpncore
import onevpncore.SocksTunnel
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * JNI bridge to the MIT/Apache-2.0 embedded Arti Tor engine (`libonevpn_tor.so`).
 * Gracefully reports unavailable when built without the Rust native slice.
 */
object OneVpnTorNative {
    private val loaded: Boolean = try {
        System.loadLibrary("onevpn_tor")
        true
    } catch (_: UnsatisfiedLinkError) {
        false
    }

    fun isAvailable(): Boolean = loaded && UsqueMasqueTunnelAdapter.isAvailable()

    @JvmStatic
    external fun nativeStart(stateDir: String, cacheDir: String, exitCountry: String): Long

    @JvmStatic
    external fun nativePort(handle: Long): Int

    @JvmStatic
    external fun nativeIsRunning(handle: Long): Boolean

    @JvmStatic
    external fun nativeStop(handle: Long)
}

/**
 * Full-tunnel adapter powered by embedded Arti Tor (`libonevpn_tor.so`) and
 * the Apache-2.0 gVisor TUN-to-SOCKS5 stack inside `onevpn-core.aar`.
 */
class TorSocksTunnelAdapter(
    private val context: Context,
    private val exitCountry: String,
    private val detachedFdProvider: () -> Int,
) : TunnelCoreAdapter {

    private var nativeHandle: Long = 0L
    private var socksTunnel: SocksTunnel? = null
    private val running = AtomicBoolean(false)

    override val engineName: String = "arti-tor"
    override val forwardsPackets: Boolean = true

    override fun start(config: TunnelCoreConfig, rules: RoutingRules): Result<Unit> {
        stop()
        if (!OneVpnTorNative.isAvailable()) {
            return Result.failure(
                IllegalStateException(
                    "Tor exit-country ($exitCountry) requires the embedded libonevpn_tor.so engine slice in this build.",
                ),
            )
        }
        return runCatching {
            val stateDir = File(context.filesDir, "arti-state").apply { mkdirs() }.absolutePath
            val cacheDir = File(context.cacheDir, "arti-cache").apply { mkdirs() }.absolutePath
            val handle = OneVpnTorNative.nativeStart(stateDir, cacheDir, exitCountry)
            if (handle == 0L) {
                throw IllegalStateException("Failed to start embedded Arti Tor client.")
            }
            val port = OneVpnTorNative.nativePort(handle)
            if (port <= 0) {
                OneVpnTorNative.nativeStop(handle)
                throw IllegalStateException("Arti Tor bound an invalid loopback port ($port).")
            }
            val fd = detachedFdProvider()
            val tunnel = try {
                Onevpncore.startSocksTunFdEx(
                    "127.0.0.1:$port",
                    fd.toLong(),
                    config.blockAds,
                    config.blockTrackers,
                    1280L,
                )
            } catch (t: Throwable) {
                runCatching { ParcelFileDescriptor.adoptFd(fd).close() }
                OneVpnTorNative.nativeStop(handle)
                throw t
            }
            nativeHandle = handle
            socksTunnel = tunnel
            running.set(true)
        }
    }

    override fun stop() {
        running.set(false)
        val tunnel = socksTunnel
        socksTunnel = null
        runCatching { tunnel?.stop() }

        val handle = nativeHandle
        nativeHandle = 0L
        if (handle != 0L) {
            runCatching { OneVpnTorNative.nativeStop(handle) }
        }
    }

    override fun isRunning(): Boolean {
        val handle = nativeHandle
        return running.get() && handle != 0L && OneVpnTorNative.nativeIsRunning(handle) && (socksTunnel?.isRunning == true)
    }
}
