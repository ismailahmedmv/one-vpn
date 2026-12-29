package app.onevpn.vpn

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import app.onevpn.MainActivity
import app.onevpn.data.AppSettings
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.model.MasterStop
import app.onevpn.model.TunnelMode

/**
 * Android Quick Settings tile for one-tap One VPN toggling directly from the
 * system notification shade.
 */
class OneVpnTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        val active = OneVpnRuntime.activeStop.value
        if (active != MasterStop.OFF) {
            OneVpnService.stop(this)
            refreshTile(MasterStop.OFF)
            return
        }

        val appSettings = AppSettings.fromContext(this)
        val settings = appSettings.current
        val targetStop = when {
            settings.tunnelMode == TunnelMode.DNS_ONLY -> MasterStop.DNS_ONLY
            settings.routingProfile.isFullMask -> MasterStop.FULL_MASK
            else -> MasterStop.FULL_SPEED
        }
        val controller = VpnSessionController(
            appSettings,
            ServerCatalog.fromAssets(assets),
            RoutingRules.fromAssets(assets),
        )
        // The app itself asks for VPN permission and shows Cloudflare's terms.
        if (VpnService.prepare(this) != null || controller.needsCloudflareTerms(targetStop)) {
            val launchIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val pending = PendingIntent.getActivity(
                    this,
                    0,
                    launchIntent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                startActivityAndCollapse(pending)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(launchIntent)
            }
            return
        }

        OneVpnService.start(this, targetStop)
        refreshTile(targetStop)
    }

    private fun refreshTile(stop: MasterStop = OneVpnRuntime.activeStop.value) {
        val tile = qsTile ?: return
        tile.label = "One VPN"
        tile.state = if (stop == MasterStop.OFF) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = stop.displayName
        }
        tile.updateTile()
    }

    companion object {
        fun requestRefresh(context: Context) {
            try {
                requestListeningState(
                    context.applicationContext,
                    ComponentName(context.applicationContext, OneVpnTileService::class.java),
                )
            } catch (_: Exception) {
                // Ignore if tile has not been added by the user.
            }
        }
    }
}
