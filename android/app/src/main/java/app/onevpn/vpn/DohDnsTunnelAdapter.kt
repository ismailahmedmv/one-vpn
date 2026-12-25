package app.onevpn.vpn

import android.os.ParcelFileDescriptor
import app.onevpn.data.RoutingRules
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.InetAddress
import java.net.Socket
import java.net.URL
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocketFactory

/**
 * Pure-Kotlin RFC 8484 DNS-over-HTTPS (DoH) forwarder reading UDP/53 queries
 * from Android's TUN descriptor, optionally returning NXDOMAIN for configured
 * ad/tracker blocklists, and forwarding allowed queries over protected HTTPS sockets.
 *
 * `forwardsPackets` is `false` so [OneVpnService] only routes DNS resolver IPs
 * into the TUN interface and never blackholes general device traffic.
 */
class DohDnsTunnelAdapter(
    private val socketProtector: (Socket) -> Boolean,
    private val tunProvider: () -> ParcelFileDescriptor?,
) : TunnelCoreAdapter {
    private val running = AtomicBoolean(false)
    private var readerThread: Thread? = null
    private var workerPool: ExecutorService? = null
    private val writeLock = Any()

    override val engineName: String = "onevpn-doh-tun"
    override val forwardsPackets: Boolean = false

    override fun start(config: TunnelCoreConfig, rules: RoutingRules): Result<Unit> {
        stop()
        val tun = tunProvider()
            ?: return Result.failure(IllegalStateException("TUN interface unavailable."))

        val endpoint = config.dnsProvider.endpoint.let { raw ->
            if (raw.startsWith("https://")) raw else DEFAULT_DOH_ENDPOINT
        }
        val pool = Executors.newFixedThreadPool(WORKER_THREADS)
        val socketFactory = ProtectingSslSocketFactory(socketProtector)
        val input = FileInputStream(tun.fileDescriptor)
        val output = FileOutputStream(tun.fileDescriptor)

        running.set(true)
        workerPool = pool

        val thread = Thread({
            val buffer = ByteArray(MTU_BUFFER_BYTES)
            while (running.get()) {
                val read = try {
                    input.read(buffer)
                } catch (_: Exception) {
                    if (!running.get()) break
                    continue
                }
                if (read <= 0) {
                    if (!running.get()) break
                    continue
                }

                val query = DohDnsPacket.parseUdpDnsQuery(buffer, read) ?: continue
                pool.execute {
                    handleQuery(query, endpoint, config, rules, socketFactory, output)
                }
            }
        }, "onevpn-doh-reader").apply {
            isDaemon = true
            start()
        }
        readerThread = thread
        return Result.success(Unit)
    }

    override fun stop() {
        running.set(false)
        readerThread?.interrupt()
        readerThread = null
        workerPool?.shutdownNow()
        workerPool = null
    }

    override fun isRunning(): Boolean = running.get()

    private fun handleQuery(
        query: UdpDnsQuery,
        endpoint: String,
        config: TunnelCoreConfig,
        rules: RoutingRules,
        socketFactory: SSLSocketFactory,
        output: FileOutputStream,
    ) {
        if (!running.get()) return

        val responseDns: ByteArray = if (
            query.queryName != null &&
            rules.shouldBlockDomain(query.queryName, config.blockAds, config.blockTrackers)
        ) {
            DohDnsPacket.buildNxDomainResponse(query.dnsPayload)
        } else {
            forwardOverDoh(endpoint, query.dnsPayload, socketFactory) ?: return
        }

        if (!running.get()) return
        val responsePacket = DohDnsPacket.buildUdpDnsResponse(query, responseDns)
        synchronized(writeLock) {
            try {
                output.write(responsePacket)
            } catch (_: Exception) {
                // Ignore write errors during shutdown.
            }
        }
    }

    private fun forwardOverDoh(
        endpoint: String,
        dnsPayload: ByteArray,
        socketFactory: SSLSocketFactory,
    ): ByteArray? {
        var connection: HttpsURLConnection? = null
        return try {
            connection = (URL(endpoint).openConnection() as HttpsURLConnection).apply {
                sslSocketFactory = socketFactory
                requestMethod = "POST"
                connectTimeout = TIMEOUT_MS
                readTimeout = TIMEOUT_MS
                doOutput = true
                useCaches = false
                setRequestProperty("Content-Type", "application/dns-message")
                setRequestProperty("Accept", "application/dns-message")
                setFixedLengthStreamingMode(dnsPayload.size)
            }
            connection.outputStream.use { it.write(dnsPayload) }
            if (connection.responseCode !in 200..299) {
                return null
            }
            connection.inputStream.use { it.readBytes() }
        } catch (_: Exception) {
            null
        } finally {
            connection?.disconnect()
        }
    }

    private class ProtectingSslSocketFactory(
        private val protector: (Socket) -> Boolean,
    ) : SSLSocketFactory() {
        private val delegate = getDefault() as SSLSocketFactory

        override fun getDefaultCipherSuites(): Array<String> = delegate.defaultCipherSuites
        override fun getSupportedCipherSuites(): Array<String> = delegate.supportedCipherSuites

        override fun createSocket(): Socket = delegate.createSocket().also { protector(it) }

        override fun createSocket(s: Socket?, host: String?, port: Int, autoClose: Boolean): Socket =
            delegate.createSocket(s, host, port, autoClose).also { protector(it) }

        override fun createSocket(host: String?, port: Int): Socket =
            delegate.createSocket(host, port).also { protector(it) }

        override fun createSocket(
            host: String?,
            port: Int,
            localHost: InetAddress?,
            localPort: Int,
        ): Socket = delegate.createSocket(host, port, localHost, localPort).also { protector(it) }

        override fun createSocket(host: InetAddress?, port: Int): Socket =
            delegate.createSocket(host, port).also { protector(it) }

        override fun createSocket(
            address: InetAddress?,
            port: Int,
            localAddress: InetAddress?,
            localPort: Int,
        ): Socket = delegate.createSocket(address, port, localAddress, localPort).also { protector(it) }
    }

    companion object {
        private const val DEFAULT_DOH_ENDPOINT = "https://security.cloudflare-dns.com/dns-query"
        private const val WORKER_THREADS = 4
        private const val MTU_BUFFER_BYTES = 4096
        private const val TIMEOUT_MS = 5000
    }
}
