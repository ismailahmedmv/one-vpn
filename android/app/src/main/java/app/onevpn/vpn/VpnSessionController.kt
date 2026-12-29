package app.onevpn.vpn

import app.onevpn.data.AppSettings
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.ConnectionState
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class ResolvedRouteTarget(
    val routeName: String,
    val endpointHost: String,
    val endpointPort: Int,
    val protocol: VPNProtocol,
    val rawCustomConfig: String?,
    val exitCountry: String = "",
    val useTor: Boolean = false,
    val isCustomProfile: Boolean = false,
)

/**
 * Pure-JVM session coordinator matching iOS `VPNStore` semantics so
 * MasterStop transitions, traffic padding, multi-hop rules, route titles,
 * and failover sequences stay 100% deterministic and unit-testable.
 */
class VpnSessionController(
    val settings: AppSettings,
    val catalog: ServerCatalog,
    val routingRules: RoutingRules,
    private val onStartTunnel: (MasterStop, ResolvedRouteTarget) -> Unit = { _, _ -> },
    private val onStopTunnel: () -> Unit = {},
) {
    private val _connectionState = MutableStateFlow<ConnectionState>(ConnectionState.Disconnected)
    val connectionState: StateFlow<ConnectionState> = _connectionState.asStateFlow()

    val isFullMaskActive: Boolean
        get() = settings.isFullMaskActive

    val effectiveTrafficPadding: Boolean
        get() = settings.effectiveTrafficPadding

    val effectiveMultiHop: Boolean
        get() = settings.effectiveMultiHop

    val currentStop: MasterStop
        get() = when (_connectionState.value) {
            is ConnectionState.Disconnected,
            is ConnectionState.Error,
            -> MasterStop.OFF

            is ConnectionState.Connecting,
            is ConnectionState.Connected,
            -> {
                val snap = settings.current
                if (snap.tunnelMode == TunnelMode.DNS_ONLY) {
                    MasterStop.DNS_ONLY
                } else if (snap.routingProfile == RoutingProfile.FULL_MASK) {
                    MasterStop.FULL_MASK
                } else {
                    MasterStop.FULL_SPEED
                }
            }
        }

    val isActive: Boolean
        get() = currentStop != MasterStop.OFF

    val activeRouteTitle: String
        get() {
            val snap = settings.current
            val custom = snap.customProfiles.firstOrNull { it.id == snap.selectedRouteId }
            val baseName = custom?.name
                ?: catalog.route(snap.selectedRouteId)?.name
                ?: catalog.servers.firstOrNull()?.name
                ?: "Automatic"
            return if (effectiveMultiHop) "Multi-Hop · $baseName" else baseName
        }

    val activeRouteSubtitle: String
        get() {
            val snap = settings.current
            val custom = snap.customProfiles.firstOrNull { it.id == snap.selectedRouteId }
            if (custom != null) {
                return "${custom.vpnProtocol.displayName} · Custom profile"
            }
            val node = catalog.route(snap.selectedRouteId) ?: catalog.servers.firstOrNull()
            return node?.city ?: "Zero-server free · Full Speed / Full Mask"
        }

    fun selectMasterStop(stop: MasterStop) {
        when (stop) {
            MasterStop.OFF -> disconnect()
            MasterStop.DNS_ONLY -> {
                settings.setTunnelMode(TunnelMode.DNS_ONLY)
                connect(stop)
            }

            MasterStop.FULL_SPEED -> {
                settings.setTunnelMode(TunnelMode.FULL_TUNNEL)
                settings.setRoutingProfile(RoutingProfile.FULL_SPEED)
                connect(stop)
            }

            MasterStop.FULL_MASK -> {
                settings.setTunnelMode(TunnelMode.FULL_TUNNEL)
                settings.setRoutingProfile(RoutingProfile.FULL_MASK)
                connect(stop)
            }
        }
    }

    /** Only Cloudflare's own network needs its terms: not Safe DNS, Tor or imported profiles. */
    fun needsCloudflareTerms(stop: MasterStop): Boolean {
        val profile = when (stop) {
            MasterStop.OFF, MasterStop.DNS_ONLY -> return false
            MasterStop.FULL_SPEED -> RoutingProfile.FULL_SPEED
            MasterStop.FULL_MASK -> RoutingProfile.FULL_MASK
        }
        val snap = settings.current
        if (snap.hasAcceptedCloudflareTerms) return false
        val target = resolveTarget(snap.copy(tunnelMode = TunnelMode.FULL_TUNNEL, routingProfile = profile))
        return !target.isCustomProfile && !target.useTor
    }

    fun resolveTarget(snap: SettingsSnapshot = settings.current): ResolvedRouteTarget {
        if (snap.tunnelMode == TunnelMode.DNS_ONLY) {
            return ResolvedRouteTarget(
                routeName = snap.dnsProvider.displayName,
                endpointHost = snap.dnsProvider.dnsIpv4Servers.firstOrNull() ?: "1.1.1.2",
                endpointPort = 443,
                protocol = VPNProtocol.AUTOMATIC,
                rawCustomConfig = null,
            )
        }
        val custom = snap.customProfiles.firstOrNull { it.id == snap.selectedRouteId }
        if (custom != null) {
            return ResolvedRouteTarget(
                routeName = custom.name,
                endpointHost = custom.host,
                endpointPort = custom.port,
                protocol = custom.vpnProtocol,
                rawCustomConfig = settings.rawConfigFor(custom.id),
                isCustomProfile = true,
            )
        }
        val node = catalog.route(snap.selectedRouteId) ?: catalog.servers.firstOrNull()
        val ladder = catalog.failoverSequence(
            server = node,
            profile = snap.routingProfile,
            preferred = snap.preferredProtocol,
        )
        val exitCountry = if (node?.id?.startsWith("tor-exit-") == true) {
            node.countryCode.uppercase()
        } else {
            ""
        }
        val useTor = when {
            exitCountry.isNotBlank() -> true
            node?.id?.startsWith("tor-") == true -> true
            node?.id == "hybrid-warp-tor" -> true
            snap.routingProfile == RoutingProfile.FULL_MASK && node?.id != "cf-warp-masque" -> true
            else -> false
        }
        return ResolvedRouteTarget(
            routeName = node?.name ?: "Automatic",
            endpointHost = node?.endpointHint ?: "198.51.100.1",
            endpointPort = 443,
            protocol = ladder.firstOrNull() ?: VPNProtocol.TOR_WEBTUNNEL,
            rawCustomConfig = null,
            exitCountry = exitCountry,
            useTor = useTor,
        )
    }

    fun syncExternalState(state: ConnectionState) {
        _connectionState.value = state
    }

    private fun connect(stop: MasterStop) {
        val target = resolveTarget()
        val message = if (stop == MasterStop.DNS_ONLY) {
            "Starting ${target.routeName}…"
        } else {
            "Connecting via ${target.protocol.displayName}…"
        }
        _connectionState.value = ConnectionState.Connecting(
            attempt = 1,
            protocolUsed = target.protocol,
            message = message,
        )
        onStartTunnel(stop, target)
    }

    fun disconnect() {
        onStopTunnel()
        _connectionState.value = ConnectionState.Disconnected
    }
}
