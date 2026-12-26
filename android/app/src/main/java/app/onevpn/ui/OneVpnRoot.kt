package app.onevpn.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CallSplit
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.onevpn.data.AppSettings
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.model.AppTheme
import app.onevpn.model.MasterStop
import app.onevpn.ui.theme.OnePalette
import app.onevpn.ui.theme.OneVpnTheme
import app.onevpn.vpn.OneVpnRuntime
import app.onevpn.vpn.OneVpnService

enum class OneTab(
    val label: String,
    val icon: ImageVector,
) {
    HOME("VPN", Icons.Rounded.Shield),
    SERVERS("Servers", Icons.Rounded.Public),
    SPLIT("Split", Icons.Rounded.CallSplit),
    SETTINGS("Settings", Icons.Rounded.Settings),
}

@Composable
fun OneVpnRoot(
    appSettings: AppSettings,
    catalog: ServerCatalog,
    routingRules: RoutingRules,
    onSelectMasterStop: (MasterStop) -> Unit,
) {
    val settings by appSettings.state.collectAsStateWithLifecycle()
    val connectionState by OneVpnRuntime.connectionState.collectAsStateWithLifecycle()
    val activeStop by OneVpnRuntime.activeStop.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var selectedTab by rememberSaveable { mutableStateOf(OneTab.HOME) }
    var pendingTrustStop by remember { mutableStateOf<MasterStop?>(null) }
    val isDark = settings.theme == AppTheme.DARK

    OneVpnTheme(appTheme = settings.theme) {
        Scaffold(
            containerColor = if (isDark) OnePalette.DarkBackground else OnePalette.LightGroupedBackground,
            bottomBar = {
                NavigationBar(
                    containerColor = if (isDark) Color(0xF00B1116) else Color(0xF2FFFFFF),
                ) {
                    val accent = OnePalette.teal(isDark)
                    OneTab.entries.forEach { tab ->
                        val selected = selectedTab == tab
                        NavigationBarItem(
                            selected = selected,
                            onClick = { selectedTab = tab },
                            icon = { Icon(tab.icon, contentDescription = tab.label) },
                            label = { Text(tab.label) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = accent,
                                selectedTextColor = accent,
                                indicatorColor = accent.copy(alpha = 0.14f),
                                unselectedIconColor = OnePalette.secondaryText(isDark),
                                unselectedTextColor = OnePalette.secondaryText(isDark),
                            ),
                        )
                    }
                }
            },
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding),
            ) {
                when (selectedTab) {
                    OneTab.HOME -> HomeScreen(
                        settings = settings,
                        catalog = catalog,
                        connectionState = connectionState,
                        currentStop = activeStop,
                        isDark = isDark,
                        onSelectStop = { stop ->
                            if (stop != MasterStop.OFF && !settings.hasSeenTrustCard) {
                                pendingTrustStop = stop
                            } else {
                                onSelectMasterStop(stop)
                            }
                        },
                        onOpenServers = { selectedTab = OneTab.SERVERS },
                        onOpenSplit = { selectedTab = OneTab.SPLIT },
                    )

                    OneTab.SERVERS -> ServersScreen(
                        settings = settings,
                        catalog = catalog,
                        isDark = isDark,
                        onSelectRoute = { routeId ->
                            appSettings.setSelectedRouteId(routeId)
                            if (activeStop != MasterStop.OFF) {
                                onSelectMasterStop(activeStop)
                            }
                            selectedTab = OneTab.HOME
                        },
                        onAddProfile = { profile ->
                            appSettings.addProfile(profile)
                            if (activeStop != MasterStop.OFF) {
                                onSelectMasterStop(activeStop)
                            }
                            selectedTab = OneTab.HOME
                        },
                        onRemoveProfile = { profile ->
                            appSettings.removeProfile(profile)
                        },
                    )

                    OneTab.SPLIT -> SplitTunnelScreen(
                        settings = settings,
                        routingRules = routingRules,
                        isDark = isDark,
                        onSetSplitMode = { mode ->
                            appSettings.setSplitMode(mode)
                            OneVpnService.reconfigureIfActive(context)
                        },
                        onSetRegionalDirect = appSettings::setRegionalDirectBypass,
                        onSetLanBypass = { enabled ->
                            appSettings.setLanBypass(enabled)
                            OneVpnService.reconfigureIfActive(context)
                        },
                        onSetTrustedWifiPause = appSettings::setTrustedWifiPause,
                        onToggleAppPackage = { pkg ->
                            appSettings.toggleAppPackage(pkg)
                            OneVpnService.reconfigureIfActive(context)
                        },
                        onAddCustomRule = appSettings::addCustomRule,
                        onRemoveCustomRule = appSettings::removeCustomRule,
                    )

                    OneTab.SETTINGS -> SettingsScreen(
                        settings = settings,
                        isDark = isDark,
                        onRegenerateId = appSettings::regenerateAnonymousId,
                        onSetTheme = appSettings::setTheme,
                        onSetDnsProvider = appSettings::setDnsProvider,
                        onSetPreferredProtocol = appSettings::setPreferredProtocol,
                        onSetTlsFragmentation = appSettings::setTlsFragmentation,
                        onSetAutoHotSwap = appSettings::setAutoHotSwap,
                        onSetBlockAds = appSettings::setBlockAds,
                        onSetBlockTrackers = appSettings::setBlockTrackers,
                        onSetKillSwitch = appSettings::setKillSwitch,
                        onSetPostQuantum = appSettings::setPostQuantum,
                        onSetTrafficPadding = appSettings::setTrafficPadding,
                        onSetBiometricLock = appSettings::setBiometricLock,
                        onSetMultiHop = appSettings::setMultiHop,
                    )
                }
            }
        }
    }

    pendingTrustStop?.let { stop ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { pendingTrustStop = null },
            title = { Text("How One VPN Routes Your Traffic") },
            text = {
                Text(
                    "• Fast (Cloudflare WARP): Nearest Cloudflare edge; hides traffic from ISP/Wi-Fi (location not selectable).\n" +
                        "• Private / Countries (Arti Tor): Multi-hop volunteer relays; masks country IP, slower, some sites show CAPTCHAs.\n" +
                        "• My Servers (BYO): Strictly uses your imported WireGuard server.\n\n" +
                        "One VPN never uses public scraped proxies.",
                )
            },
            confirmButton = {
                androidx.compose.material3.TextButton(
                    onClick = {
                        appSettings.setHasSeenTrustCard(true)
                        pendingTrustStop = null
                        onSelectMasterStop(stop)
                    },
                ) {
                    Text("Got It & Connect")
                }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { pendingTrustStop = null }) {
                    Text("Cancel")
                }
            },
        )
    }
}
