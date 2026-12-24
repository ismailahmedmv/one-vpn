package app.onevpn

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.onevpn.model.AppTheme
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.ui.OneVpnRoot
import app.onevpn.vpn.OneVpnService

class MainActivity : ComponentActivity() {

    private var pendingMasterStop: MasterStop? = null

    private val vpnPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        val stop = pendingMasterStop
        pendingMasterStop = null
        if (result.resultCode == RESULT_OK && stop != null && stop != MasterStop.OFF) {
            maybeRequestNotificationPermission()
            OneVpnService.start(this, stop)
        }
    }

    private val notificationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { _ ->
        // Foreground VPN service runs regardless of notification permission result.
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as OneVpnApp

        setContent {
            val settings by app.appSettings.state.collectAsStateWithLifecycle()
            val isDark = settings.theme == AppTheme.DARK

            LaunchedEffect(isDark) {
                enableEdgeToEdge(
                    statusBarStyle = if (isDark) {
                        SystemBarStyle.dark(Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
                    },
                    navigationBarStyle = if (isDark) {
                        SystemBarStyle.dark(Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
                    },
                )
            }

            OneVpnRoot(
                appSettings = app.appSettings,
                catalog = app.serverCatalog,
                routingRules = app.routingRules,
                onSelectMasterStop = { stop -> handleMasterStopSelection(app, stop) },
            )
        }
    }

    private fun handleMasterStopSelection(app: OneVpnApp, stop: MasterStop) {
        when (stop) {
            MasterStop.OFF -> {
                OneVpnService.stop(this)
            }

            MasterStop.DNS_ONLY -> {
                app.appSettings.setTunnelMode(TunnelMode.DNS_ONLY)
                requestStartVpn(stop)
            }

            MasterStop.FULL_SPEED -> {
                app.appSettings.setTunnelMode(TunnelMode.FULL_TUNNEL)
                app.appSettings.setRoutingProfile(RoutingProfile.FULL_SPEED)
                requestStartVpn(stop)
            }

            MasterStop.FULL_MASK -> {
                app.appSettings.setTunnelMode(TunnelMode.FULL_TUNNEL)
                app.appSettings.setRoutingProfile(RoutingProfile.FULL_MASK)
                requestStartVpn(stop)
            }
        }
    }

    private fun requestStartVpn(stop: MasterStop) {
        val consentIntent = VpnService.prepare(this)
        if (consentIntent != null) {
            // Request VPN consent alone first so Android 13+ permission dialogs never collide.
            pendingMasterStop = stop
            vpnPermissionLauncher.launch(consentIntent)
        } else {
            maybeRequestNotificationPermission()
            OneVpnService.start(this, stop)
        }
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
    }
}
