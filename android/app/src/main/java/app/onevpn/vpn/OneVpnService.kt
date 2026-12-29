package app.onevpn.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import app.onevpn.MainActivity
import app.onevpn.R
import app.onevpn.data.AppSettings
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.ConnectionState
import app.onevpn.model.MasterStop
import app.onevpn.model.SplitTunnelMode
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import java.io.File
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Native Android [VpnService] providing OS-level per-app split tunneling
 * (`addDisallowedApplication` / `addAllowedApplication`), LAN route exclusions,
 * encrypted DoH forwarding ([DohDnsTunnelAdapter]), and real Cloudflare WARP
 * MASQUE packet forwarding ([UsqueMasqueTunnelAdapter]) when `onevpn-core.aar`
 * is bundled.
 */
class OneVpnService : VpnService() {

    @Volatile
    private var tunnelInterface: ParcelFileDescriptor? = null

    @Volatile
    private var coreAdapter: TunnelCoreAdapter? = null
    /** True while [tunnelInterface] captures all traffic, not only DNS. */
    @Volatile
    private var tunnelCapturesAll = false

    /** All traffic went through a working VPN and the user has not turned it off since. */
    @Volatile
    private var protectionEstablished = false
    private val startExecutor = Executors.newSingleThreadExecutor()
    private val teardownExecutor = Executors.newSingleThreadExecutor()
    private val startGeneration = AtomicInteger(0)
    private val reconfigureHandler = Handler(Looper.getMainLooper())
    private val reconfigureRunnable = Runnable {
        val stop = activeStop
        if (stop != null) startTunnel(stop) else stopSelf(lastStartId)
    }

    @Volatile
    private var lastErrorMessage: String? = null

    /**
     * Always passed to [stopSelf], which then does nothing if a newer start is on its way.
     * Stopping anyway crashes the app, because Android still expects that start to go foreground.
     */
    @Volatile
    private var lastStartId = -1

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel()
                return START_NOT_STICKY
            }

            ACTION_RECONFIGURE -> {
                reconfigureHandler.removeCallbacks(reconfigureRunnable)
                reconfigureHandler.postDelayed(reconfigureRunnable, 800L)
                return START_STICKY
            }

            ACTION_START -> {
                val stopIndex = intent.getIntExtra(EXTRA_MASTER_STOP, MasterStop.FULL_SPEED.index)
                val requestedStop = MasterStop.fromIndex(stopIndex)
                if (requestedStop == MasterStop.OFF) {
                    stopTunnel()
                    return START_NOT_STICKY
                }
                startTunnel(requestedStop)
                return START_STICKY
            }

            else -> {
                // Handle Android "Always-on VPN" starts where action may be null or SERVICE_INTERFACE.
                val settings = AppSettings.fromContext(this)
                val snap = settings.current
                val restoredStop = when {
                    snap.tunnelMode == TunnelMode.DNS_ONLY -> MasterStop.DNS_ONLY
                    snap.routingProfile.isFullMask -> MasterStop.FULL_MASK
                    else -> MasterStop.FULL_SPEED
                }
                // Android restarted us, so the user was protected before.
                startTunnel(restoredStop, resuming = true)
                return START_STICKY
            }
        }
    }

    override fun onRevoke() {
        stopTunnel()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnel(preserveError = lastErrorMessage != null)
        startExecutor.shutdownNow()
        teardownExecutor.shutdown()
        super.onDestroy()
    }

    private fun startTunnel(stop: MasterStop, resuming: Boolean = false) {
        reconfigureHandler.removeCallbacks(reconfigureRunnable)
        lastErrorMessage = null
        activeStop = stop
        val gen = startGeneration.incrementAndGet()
        val startId = lastStartId
        val settings = AppSettings.fromContext(this)
        val catalog = ServerCatalog.fromAssets(assets)
        val rules = RoutingRules.fromAssets(assets)
        val controller = VpnSessionController(settings, catalog, rules)
        val snap = settings.current
        val target = controller.resolveTarget()

        OneVpnRuntime.publish(
            state = ConnectionState.Connecting(
                attempt = 1,
                protocolUsed = target.protocol,
                message = if (stop == MasterStop.DNS_ONLY) {
                    "Starting ${target.routeName}…"
                } else {
                    "Connecting via ${target.protocol.displayName}…"
                },
            ),
            stop = stop,
        )

        ensureNotificationChannel()
        val notification = buildNotification(
            title = "One VPN · ${stop.displayName}",
            subtitle = "${target.routeName} · ${target.protocol.displayName}",
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        // Run registration (HTTPS) and TUN startup off the main thread.
        startExecutor.execute {
            if (startGeneration.get() != gen) return@execute

            // #3 Validate Allow Only BEFORE tearing down an active VPN tunnel so
            // switching modes with zero apps never drops an active connection.
            if (stop != MasterStop.DNS_ONLY && snap.splitMode == SplitTunnelMode.INCLUDE) {
                val hasInstalledAllowed = snap.selectedAppPackages.any { pkg ->
                    pkg != packageName && runCatching {
                        packageManager.getPackageInfo(pkg, 0)
                    }.isSuccess
                }
                if (!hasInstalledAllowed) {
                    val msg = "Select at least one installed app for Allow Only mode, or switch to Exceptions."
                    Log.w(TAG, msg)
                    if (tunnelInterface == null) {
                        activeStop = null
                        lastErrorMessage = msg
                        OneVpnRuntime.publish(ConnectionState.Error(msg), MasterStop.OFF)
                        stopForegroundCompat()
                        stopSelf(startId)
                        OneVpnTileService.requestRefresh(this@OneVpnService)
                    } else {
                        OneVpnRuntime.publish(ConnectionState.Error(msg), stop)
                    }
                    return@execute
                }
            }

            // #5 Keep the old tunnel alive until the replacement TUN is established.
            val previousAdapter = coreAdapter
            val previousTun = tunnelInterface
            if (resuming) protectionEstablished = true
            // An interface alone proves nothing: a replaced start can leave one that never connected.
            val wasProtected = protectionEstablished
            var installedNew = false

            try {
                val useTorExit = (stop != MasterStop.DNS_ONLY) && (target.useTor || target.exitCountry.isNotBlank())
                val useWireGuardByo = !useTorExit &&
                    (stop != MasterStop.DNS_ONLY) &&
                    target.protocol == VPNProtocol.WIREGUARD &&
                    !target.rawCustomConfig.isNullOrBlank() &&
                    WireGuardTunnelAdapter.isAvailable()
                if (target.isCustomProfile && !useWireGuardByo && stop != MasterStop.DNS_ONLY) {
                    throw IllegalStateException("Unsupported or incomplete custom profile configuration.")
                }
                val useUsqueMasque = !useTorExit &&
                    !useWireGuardByo &&
                    (stop != MasterStop.DNS_ONLY) &&
                    UsqueMasqueTunnelAdapter.isAvailable()
                if (stop != MasterStop.DNS_ONLY && !useTorExit && !useWireGuardByo && !useUsqueMasque) {
                    // Only DNS would be protected, but the app would say that everything is.
                    throw IllegalStateException("This version of One VPN is missing its VPN engine. Update the app, or use Safe DNS.")
                }
                val usqueConfigPath = File(filesDir, "usque-config.json").absolutePath

                val wgInfo = if (useWireGuardByo) {
                    WireGuardTunnelAdapter.parseConfig(target.rawCustomConfig!!).getOrThrow()
                } else {
                    null
                }
                val tunnelInfo = if (useUsqueMasque) {
                    val activeDnsCsv = readActiveNetworkDnsCsv()
                    UsqueMasqueTunnelAdapter.configureAndroidNet(activeDnsCsv)
                    Log.i(TAG, "Registering WARP device (dns=${activeDnsCsv.ifBlank { "default" }})")
                    UsqueMasqueTunnelAdapter.ensureRegistered(
                        usqueConfigPath,
                        "One VPN Android",
                        termsAccepted = snap.hasAcceptedCloudflareTerms,
                    ).getOrThrow()
                } else {
                    null
                }
                if (startGeneration.get() != gen) return@execute

                val routeAllTraffic = useTorExit || useWireGuardByo || useUsqueMasque
                val builder = buildVpnInterface(snap, stop, routeAllTraffic, tunnelInfo, wgInfo)
                val tun = builder.establish()
                    ?: throw IllegalStateException("VPN permission not granted or tunnel interface unavailable.")
                if (startGeneration.get() != gen) {
                    runCatching { tun.close() }
                    return@execute
                }
                tunnelInterface = tun
                tunnelCapturesAll = routeAllTraffic
                installedNew = true
                closeResources(previousAdapter, previousTun)

                val adapter: TunnelCoreAdapter = when {
                    useTorExit -> TorSocksTunnelAdapter(
                        context = this@OneVpnService,
                        exitCountry = target.exitCountry,
                        detachedFdProvider = {
                            ParcelFileDescriptor.dup(tun.fileDescriptor).detachFd()
                        },
                    )
                    useWireGuardByo -> WireGuardTunnelAdapter(
                        rawConfig = target.rawCustomConfig!!,
                        detachedFdProvider = {
                            ParcelFileDescriptor.dup(tun.fileDescriptor).detachFd()
                        },
                    )
                    useUsqueMasque -> UsqueMasqueTunnelAdapter(
                        configPath = usqueConfigPath,
                        detachedFdProvider = {
                            ParcelFileDescriptor.dup(tun.fileDescriptor).detachFd()
                        },
                    )
                    else -> DohDnsTunnelAdapter(
                        socketProtector = { socket -> protect(socket) },
                        tunProvider = { tunnelInterface },
                    )
                }
                coreAdapter = adapter

                val coreConfig = TunnelCoreConfig(
                    tunnelMode = snap.tunnelMode,
                    routingProfile = snap.routingProfile,
                    protocol = target.protocol,
                    endpointHost = wgInfo?.endpointHost?.ifBlank { null }
                        ?: tunnelInfo?.let { if (stop == MasterStop.FULL_MASK) it.endpointH2V4 else it.endpointV4 }
                        ?: target.endpointHost,
                    endpointPort = target.endpointPort,
                    dnsProvider = snap.dnsProvider,
                    killSwitch = snap.killSwitch,
                    postQuantum = snap.postQuantum,
                    effectiveTrafficPadding = snap.effectiveTrafficPadding,
                    effectiveMultiHop = snap.effectiveMultiHop,
                    tlsFragmentation = snap.tlsFragmentation,
                    blockAds = snap.blockAds,
                    blockTrackers = snap.blockTrackers,
                    regionalDirectBypass = snap.regionalDirectBypass,
                    lanBypass = snap.lanBypass,
                    rawCustomConfig = target.rawCustomConfig,
                    tunFd = tun.fd,
                )
                adapter.start(coreConfig, rules).getOrThrow()
                if (startGeneration.get() != gen) {
                    // A queued newer start replaces this interface without a gap.
                    if (activeStop == null) closeTunnelResources()
                    return@execute
                }
                protectionEstablished = routeAllTraffic

                val transportLabel = when {
                    stop == MasterStop.DNS_ONLY -> "Encrypted DoH"
                    useTorExit && target.exitCountry.isNotBlank() -> "Tor Exit · ${target.exitCountry}"
                    useTorExit -> "Tor Multi-Hop · Full Mask"
                    useWireGuardByo -> "WireGuard"
                    useUsqueMasque && stop == MasterStop.FULL_MASK -> "MASQUE HTTP/2 · PQ"
                    useUsqueMasque -> "MASQUE HTTP/3"
                    else -> target.protocol.displayName
                }
                val connectedState = ConnectionState.Connected(
                    sinceEpochMs = System.currentTimeMillis(),
                    routeName = target.routeName,
                    protocolUsed = target.protocol,
                    activeStop = stop,
                )
                OneVpnRuntime.publish(connectedState, stop)
                updateNotification(
                    title = "One VPN · ${stop.displayName}",
                    subtitle = "${target.routeName} · $transportLabel",
                )
                OneVpnTileService.requestRefresh(this)
            } catch (t: Throwable) {
                Log.e(TAG, "Failed to start VPN ($stop)", t)
                if (startGeneration.get() != gen && activeStop != null) {
                    // A queued newer start replaces this interface without a gap.
                    return@execute
                }
                if (startGeneration.get() == gen &&
                    KillSwitchPolicy.shouldBlock(snap.killSwitch, stop, wasProtected) &&
                    holdBlockingInterface(snap, stop)
                ) {
                    if (startGeneration.get() != gen) {
                        // Turned off meanwhile, so do not leave the block behind.
                        if (activeStop == null) closeTunnelResources()
                        return@execute
                    }
                    val reason = t.message?.ifBlank { null } ?: t.javaClass.simpleName
                    val msg = "$reason\n${KillSwitchPolicy.BLOCKED_HINT}"
                    lastErrorMessage = msg
                    OneVpnRuntime.publish(ConnectionState.Error(msg, blocksInternet = true), stop)
                    updateNotification(title = "Internet blocked", subtitle = KillSwitchPolicy.BLOCKED_HINT)
                    OneVpnTileService.requestRefresh(this)
                    reconfigureHandler.postDelayed(reconfigureRunnable, KillSwitchPolicy.RETRY_DELAY_MS)
                    return@execute
                }
                if (installedNew) {
                    closeTunnelResources()
                }
                if (startGeneration.get() == gen) {
                    activeStop = null
                    val msg = t.message?.ifBlank { null } ?: t.javaClass.simpleName
                    lastErrorMessage = msg
                    if (!installedNew) {
                        protectionEstablished = false
                        closeResources(previousAdapter, previousTun)
                        coreAdapter = null
                        tunnelInterface = null
                    }
                    OneVpnRuntime.publish(
                        state = ConnectionState.Error(msg),
                        stop = MasterStop.OFF,
                    )
                    stopForegroundCompat()
                    stopSelf(startId)
                    OneVpnTileService.requestRefresh(this)
                }
            }
        }
    }

    /**
     * Stops the engine but keeps an interface that captures all traffic. Nothing
     * reads it, so packets are dropped instead of leaving with the real IP address.
     */
    private fun holdBlockingInterface(snap: SettingsSnapshot, stop: MasterStop): Boolean {
        val adapter = coreAdapter
        coreAdapter = null
        runCatching { adapter?.stop() }
        if (tunnelInterface != null && tunnelCapturesAll) return true

        val narrow = tunnelInterface
        val blocking = runCatching {
            buildVpnInterface(snap, stop, routeAllTraffic = true, tunnelInfo = null, wgInfo = null).establish()
        }.getOrNull() ?: return false
        tunnelInterface = blocking
        tunnelCapturesAll = true
        runCatching { narrow?.close() }
        return true
    }

    private fun buildVpnInterface(
        snap: SettingsSnapshot,
        stop: MasterStop,
        routeAllTraffic: Boolean,
        tunnelInfo: UsqueTunnelInfo?,
        wgInfo: WireGuardTunnelInfo?,
    ): Builder {
        val ipv4Address = wgInfo?.ipv4?.substringBefore("/")?.ifBlank { null }
            ?: tunnelInfo?.ipv4?.substringBefore("/")?.ifBlank { "172.16.0.2" }
            ?: "10.8.0.2"
        val mtu = wgInfo?.mtu?.coerceIn(1280, 1500) ?: 1280
        val builder = Builder()
            .setSession("One VPN · ${stop.displayName}")
            .setMtu(mtu)
            .addAddress(ipv4Address, 32)

        if (!routeAllTraffic) {
            builder.allowBypass()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        // Configure DNS servers for both Full Tunnel and DNS-Only protection.
        val dnsServers = when {
            !wgInfo?.dns.isNullOrBlank() -> wgInfo!!.dns
                .split(",")
                .map { it.trim().substringBefore("/") }
                .filter { it.isNotEmpty() }
            else -> snap.dnsProvider.dnsIpv4Servers
        }
        val effectiveDnsServers = dnsServers.ifEmpty { listOf("1.1.1.2", "1.0.0.2") }
        effectiveDnsServers.forEach { server -> builder.addDnsServer(server) }

        if (!routeAllTraffic) {
            // Route only the configured DNS resolver IPs into the local TUN interface
            // so normal traffic stays online while DNS queries are forwarded over DoH.
            effectiveDnsServers.forEach { ip -> builder.addRoute(ip, 32) }
        } else {
            // Dual-stack IPv4 + IPv6 tunnel prevents IPv6 traffic from bypassing the VPN.
            val ipv6Address = wgInfo?.ipv6?.substringBefore("/")?.ifBlank { null }
                ?: tunnelInfo?.ipv6?.substringBefore("/")?.ifBlank { "fd00:1::2" }
                ?: "fd00:1::2"
            builder.addAddress(ipv6Address, 128)
            if (snap.lanBypass) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    builder.addRoute("0.0.0.0", 0)
                    for (cidr in RoutingRules.LAN_EXCLUDED_CIDRS) {
                        val addr = InetAddress.getByName(cidr.address)
                        if (isValidVpnExcludeAddress(addr, cidr.prefixLength)) {
                            runCatching {
                                builder.excludeRoute(IpPrefix(addr, cidr.prefixLength))
                            }.onFailure {
                                Log.w(TAG, "Skipped excludeRoute ${cidr.address}/${cidr.prefixLength}: ${it.message}")
                            }
                        }
                    }
                    builder.addRoute("::", 0)
                    for ((addrText, prefixLen) in IPV6_LAN_EXCLUDED_PREFIXES) {
                        val addr = InetAddress.getByName(addrText)
                        if (isValidVpnExcludeAddress(addr, prefixLen)) {
                            runCatching {
                                builder.excludeRoute(IpPrefix(addr, prefixLen))
                            }.onFailure {
                                Log.w(TAG, "Skipped excludeRoute $addrText/$prefixLen: ${it.message}")
                            }
                        }
                    }
                    // #2 Apply user custom CIDR exceptions on API 33+.
                    if (snap.splitMode == SplitTunnelMode.EXCLUDE) {
                        for (rule in snap.customRules) {
                            RoutingRules.parseIpv4Cidr(rule)?.let { cidr ->
                                val addr = InetAddress.getByName(cidr.address)
                                if (isValidVpnExcludeAddress(addr, cidr.prefixLength)) {
                                    runCatching { builder.excludeRoute(IpPrefix(addr, cidr.prefixLength)) }
                                }
                            }
                            RoutingRules.parseIpv6Cidr(rule)?.let { (addrText, prefixLen) ->
                                val addr = InetAddress.getByName(addrText)
                                if (isValidVpnExcludeAddress(addr, prefixLen)) {
                                    runCatching { builder.excludeRoute(IpPrefix(addr, prefixLen)) }
                                }
                            }
                        }
                    }
                } else {
                    for (cidr in RoutingRules.computePublicIpv4RoutesExcludingLan()) {
                        builder.addRoute(cidr.address, cidr.prefixLength)
                    }
                    // Route global unicast IPv6 while naturally bypassing ::1, fe80::/10, and fc00::/7.
                    builder.addRoute("2000::", 3)
                }
            } else {
                builder.addRoute("0.0.0.0", 0)
                builder.addRoute("::", 0)
            }
        }

        applyPerAppSplitTunneling(builder, snap)
        return builder
    }

    private fun applyPerAppSplitTunneling(builder: Builder, snap: SettingsSnapshot) {
        val selfPackage = packageName
        when (snap.splitMode) {
            SplitTunnelMode.EXCLUDE -> {
                safeDisallowPackage(builder, selfPackage)
                for (pkg in snap.selectedAppPackages) {
                    if (pkg != selfPackage) {
                        safeDisallowPackage(builder, pkg)
                    }
                }
            }

            SplitTunnelMode.INCLUDE -> {
                var addedAllowed = 0
                for (pkg in snap.selectedAppPackages) {
                    if (pkg != selfPackage && safeAllowPackage(builder, pkg)) {
                        addedAllowed++
                    }
                }
                if (addedAllowed == 0) {
                    throw IllegalStateException(
                        "Select at least one installed app for Allow Only mode, or switch to Exceptions.",
                    )
                }
            }
        }
    }

    private fun safeDisallowPackage(builder: Builder, pkg: String) {
        try {
            builder.addDisallowedApplication(pkg)
        } catch (_: PackageManager.NameNotFoundException) {
            // Ignore uninstalled packages saved in preferences.
        }
    }

    private fun safeAllowPackage(builder: Builder, pkg: String): Boolean =
        try {
            builder.addAllowedApplication(pkg)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            // Ignore uninstalled packages saved in preferences.
            false
        }

    private fun isValidVpnExcludeAddress(addr: InetAddress, prefixLength: Int): Boolean {
        if (addr.isAnyLocalAddress && prefixLength != 0) return false
        if (addr.isLoopbackAddress || addr.isLinkLocalAddress || addr.isMulticastAddress) return false
        return true
    }

    private fun readActiveNetworkDnsCsv(): String =
        runCatching {
            val cm = getSystemService(ConnectivityManager::class.java) ?: return@runCatching ""
            val network = cm.activeNetwork ?: return@runCatching ""
            val lp = cm.getLinkProperties(network) ?: return@runCatching ""
            lp.dnsServers.mapNotNull { it.hostAddress }.joinToString(",")
        }.getOrDefault("")

    private fun stopTunnel(preserveError: Boolean = false) {
        reconfigureHandler.removeCallbacks(reconfigureRunnable)
        activeStop = null
        protectionEstablished = false
        startGeneration.incrementAndGet()
        val adapterToClose = coreAdapter
        val tunToClose = tunnelInterface
        coreAdapter = null
        tunnelInterface = null
        // #8 Serialize teardown off the main thread to avoid ANRs during Tor shutdown.
        teardownExecutor.execute {
            closeResources(adapterToClose, tunToClose)
        }
        if (!preserveError) {
            lastErrorMessage = null
            OneVpnRuntime.publish(ConnectionState.Disconnected, MasterStop.OFF)
        }
        stopForegroundCompat()
        stopSelf(lastStartId)
        OneVpnTileService.requestRefresh(this)
    }

    private fun closeTunnelResources() {
        protectionEstablished = false
        val adapterToClose = coreAdapter
        val tunToClose = tunnelInterface
        coreAdapter = null
        tunnelInterface = null
        closeResources(adapterToClose, tunToClose)
    }

    private fun closeResources(adapter: TunnelCoreAdapter?, tun: ParcelFileDescriptor?) {
        runCatching { adapter?.stop() }
        runCatching { tun?.close() }
    }

    private fun stopForegroundCompat() {
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun ensureNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.vpn_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.vpn_channel_description)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(title: String, subtitle: String): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, OneVpnService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_tile_shield)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setContentIntent(openAppIntent)
            .setOngoing(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .addAction(0, getString(R.string.vpn_notification_disconnect), stopIntent)
            .build()
    }

    private fun updateNotification(title: String, subtitle: String) {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(NOTIFICATION_ID, buildNotification(title, subtitle))
    }

    companion object {
        private const val TAG = "OneVpnService"
        private const val CHANNEL_ID = "one_vpn_tunnel"
        private const val NOTIFICATION_ID = 1042
        private const val ACTION_START = "app.onevpn.action.START_VPN"
        private const val ACTION_STOP = "app.onevpn.action.STOP_VPN"
        private const val ACTION_RECONFIGURE = "app.onevpn.action.RECONFIGURE_VPN"
        private const val EXTRA_MASTER_STOP = "app.onevpn.extra.MASTER_STOP"

        @Volatile
        private var activeStop: MasterStop? = null

        private val IPV6_LAN_EXCLUDED_PREFIXES = listOf(
            "fc00::" to 7,
        )

        fun start(context: Context, stop: MasterStop) {
            val intent = Intent(context, OneVpnService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_MASTER_STOP, stop.index)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        fun reconfigureIfActive(context: Context) {
            if (activeStop == null) return
            val intent = Intent(context, OneVpnService::class.java).setAction(ACTION_RECONFIGURE)
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                // Ignore background start restriction if service is already stopping.
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, OneVpnService::class.java).setAction(ACTION_STOP)
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                OneVpnRuntime.publish(ConnectionState.Disconnected, MasterStop.OFF)
            }
        }
    }
}
