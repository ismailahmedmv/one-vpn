package app.onevpn

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.onevpn.model.AppTheme
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.ui.NoLongScreenshots
import app.onevpn.ui.OneVpnRoot
import app.onevpn.ui.theme.OnePalette
import app.onevpn.vpn.OneVpnService

class MainActivity : FragmentActivity() {

    private var pendingMasterStop: MasterStop? = null
    private var appLocked by mutableStateOf(false)
    private var lockError by mutableStateOf<String?>(null)
    private var backgroundedSinceUnlock = true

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
        if (app.appSettings.current.biometricLock) {
            appLocked = true
        }

        setContent {
            val settings by app.appSettings.state.collectAsStateWithLifecycle()
            val isDark = settings.theme == AppTheme.DARK
            val savedState = rememberSaveableStateHolder()
            NoLongScreenshots()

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

            LaunchedEffect(settings.biometricLock) {
                if (!settings.biometricLock) {
                    appLocked = false
                    lockError = null
                }
            }

            Box(modifier = Modifier.fillMaxSize()) {
                // Leave the app out while locked: under the lock screen it would still take taps.
                if (!settings.biometricLock || !appLocked) {
                    savedState.SaveableStateProvider("app") {
                        OneVpnRoot(
                            appSettings = app.appSettings,
                            catalog = app.serverCatalog,
                            routingRules = app.routingRules,
                            onSelectMasterStop = { stop -> handleMasterStopSelection(app, stop) },
                        )
                    }
                } else {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                if (isDark) OnePalette.DarkBackground else OnePalette.LightGroupedBackground,
                            )
                            .padding(32.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Lock,
                            contentDescription = "Locked",
                            tint = OnePalette.teal(isDark),
                            modifier = Modifier.size(56.dp),
                        )
                        Text(
                            text = "One VPN Locked",
                            style = MaterialTheme.typography.headlineSmall,
                            fontWeight = FontWeight.Bold,
                            color = OnePalette.primaryText(isDark),
                        )
                        Text(
                            text = "Authenticate with fingerprint, face, or device PIN to continue.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = OnePalette.secondaryText(isDark),
                            textAlign = TextAlign.Center,
                        )
                        lockError?.let { err ->
                            Text(
                                text = err,
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.dangerText(isDark),
                                textAlign = TextAlign.Center,
                            )
                        }
                        Button(
                            onClick = { promptBiometricUnlock() },
                            colors = ButtonDefaults.buttonColors(containerColor = OnePalette.teal(isDark)),
                        ) {
                            Text("Unlock")
                        }
                    }
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()
        backgroundedSinceUnlock = true
    }

    override fun onResume() {
        super.onResume()
        val app = application as OneVpnApp
        if (app.appSettings.current.biometricLock && backgroundedSinceUnlock) {
            backgroundedSinceUnlock = false
            appLocked = true
            promptBiometricUnlock()
        }
    }

    private fun promptBiometricUnlock() {
        lockError = null
        val authenticators =
            BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL
        val canAuth = BiometricManager.from(this).canAuthenticate(authenticators)
        if (canAuth != BiometricManager.BIOMETRIC_SUCCESS) {
            // Avoid permanently trapping users on devices with no lock screen enrolled.
            appLocked = false
            return
        }
        val executor = ContextCompat.getMainExecutor(this)
        val prompt = BiometricPrompt(
            this,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    appLocked = false
                    lockError = null
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    lockError = errString.toString()
                }
            },
        )
        val promptInfo = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Unlock One VPN")
            .setSubtitle("Verify your identity to access settings and imported profiles")
            .setAllowedAuthenticators(authenticators)
            .build()
        prompt.authenticate(promptInfo)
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
