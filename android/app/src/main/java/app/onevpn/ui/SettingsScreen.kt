package app.onevpn.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.EnhancedEncryption
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Fingerprint
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.VpnKey
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.onevpn.BuildConfig
import app.onevpn.data.AndroidKeystoreProfileSecretStore
import app.onevpn.data.FirebaseAnonymousAuthService
import app.onevpn.data.SettingsSnapshot
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.VPNProtocol
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.GradientIconBadge
import app.onevpn.ui.theme.OnePalette
import app.onevpn.ui.theme.OneSegmentedControl
import app.onevpn.ui.theme.OneSwitch

@Composable
fun SettingsScreen(
    settings: SettingsSnapshot,
    isDark: Boolean,
    onRegenerateId: () -> Unit,
    onSetTheme: (AppTheme) -> Unit,
    onSetDnsProvider: (DNSProvider) -> Unit,
    onSetPreferredProtocol: (VPNProtocol) -> Unit,
    onSetTlsFragmentation: (Boolean) -> Unit,
    onSetAutoHotSwap: (Boolean) -> Unit,
    onSetBlockAds: (Boolean) -> Unit,
    onSetBlockTrackers: (Boolean) -> Unit,
    onSetKillSwitch: (Boolean) -> Unit,
    onSetPostQuantum: (Boolean) -> Unit,
    onSetTrafficPadding: (Boolean) -> Unit,
    onSetBiometricLock: (Boolean) -> Unit,
    onSetMultiHop: (Boolean) -> Unit,
) {
    var showAdvanced by remember { mutableStateOf(false) }
    var protocolMenuExpanded by remember { mutableStateOf(false) }
    val fullMaskActive = settings.isFullMaskActive

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (isDark) OnePalette.DarkBackground else OnePalette.LightGroupedBackground)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(
            text = "Settings",
            style = MaterialTheme.typography.headlineLarge,
            fontWeight = FontWeight.Bold,
            color = OnePalette.primaryText(isDark),
            modifier = Modifier.padding(top = 4.dp),
        )

        val context = LocalContext.current
        val coroutineScope = rememberCoroutineScope()
        val firebaseService = remember(context) {
            FirebaseAnonymousAuthService(AndroidKeystoreProfileSecretStore(context))
        }
        var firebaseUid by remember { mutableStateOf(firebaseService.currentSession?.uid) }
        var firebaseBusy by remember { mutableStateOf(false) }
        var firebaseError by remember { mutableStateOf<String?>(null) }

        // Account
        SettingsSection(title = "ACCOUNT", footer = "Free forever. No email address, phone number, or browsing logs.", isDark = isDark) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                GradientIconBadge(
                    icon = Icons.Rounded.VpnKey,
                    topColor = Color(0xFF26B3C4),
                    bottomColor = Color(0xFF0A7A85),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = "Anonymous ID",
                        style = MaterialTheme.typography.labelSmall,
                        color = OnePalette.secondaryText(isDark),
                    )
                    Text(
                        text = settings.anonymousId,
                        style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                        fontWeight = FontWeight.SemiBold,
                        color = OnePalette.primaryText(isDark),
                    )
                }
                TextButton(onClick = onRegenerateId) {
                    Text("New ID", color = OnePalette.teal(isDark), fontWeight = FontWeight.SemiBold)
                }
            }
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = "Optional Cloud Session",
                        style = MaterialTheme.typography.bodyMedium,
                        color = OnePalette.primaryText(isDark),
                    )
                    Text(
                        text = when {
                            firebaseUid != null -> "Connected · ${firebaseUid!!.take(8)}…"
                            firebaseService.isConfigured -> "Anonymous Firebase Auth ready"
                            else -> "Local-only ID (optional Firebase config not bundled)"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = OnePalette.secondaryText(isDark),
                    )
                }
                if (firebaseUid != null) {
                    TextButton(onClick = {
                        firebaseService.signOut()
                        firebaseUid = null
                    }) {
                        Text("Sign Out", color = OnePalette.teal(isDark), fontWeight = FontWeight.SemiBold)
                    }
                } else if (firebaseService.isConfigured) {
                    TextButton(
                        enabled = !firebaseBusy,
                        onClick = {
                            firebaseBusy = true
                            firebaseError = null
                            coroutineScope.launch {
                                val result = withContext(Dispatchers.IO) {
                                    runCatching { firebaseService.signInAnonymously() }
                                }
                                result.onSuccess { firebaseUid = it.uid }
                                    .onFailure { firebaseError = it.message ?: "Auth failed" }
                                firebaseBusy = false
                            }
                        },
                    ) {
                        Text(
                            if (firebaseBusy) "Connecting…" else "Connect",
                            color = OnePalette.teal(isDark),
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
            firebaseError?.let { err ->
                Text(
                    text = err,
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.DangerRed,
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp),
                )
            }
        }

        // Appearance
        SettingsSection(title = "APPEARANCE", isDark = isDark) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                GradientIconBadge(
                    icon = if (isDark) Icons.Rounded.DarkMode else Icons.Rounded.LightMode,
                    topColor = if (isDark) Color(0xFF7D7AFF) else Color(0xFFFFB340),
                    bottomColor = if (isDark) Color(0xFF4A47C2) else Color(0xFFFF9500),
                )
                OneSegmentedControl(
                    options = AppTheme.entries.map { it.displayName },
                    selectedIndex = AppTheme.entries.indexOf(settings.theme),
                    isDark = isDark,
                    onSelect = { idx -> onSetTheme(AppTheme.entries[idx]) },
                    modifier = Modifier.weight(1f),
                )
            }
        }

        // DNS Protection
        SettingsSection(title = "DNS PROTECTION", isDark = isDark) {
            DNSProvider.entries.forEachIndexed { index, provider ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onSetDnsProvider(provider) }
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = provider.displayName,
                            style = MaterialTheme.typography.bodyLarge,
                            color = OnePalette.primaryText(isDark),
                        )
                        Text(
                            text = provider.subtitle,
                            style = MaterialTheme.typography.bodySmall,
                            color = OnePalette.secondaryText(isDark),
                        )
                    }
                    if (settings.dnsProvider == provider) {
                        Icon(
                            imageVector = Icons.Rounded.Check,
                            contentDescription = "Selected",
                            tint = OnePalette.teal(isDark),
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
                if (index < DNSProvider.entries.lastIndex) {
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }
        }

        // Connection
        SettingsSection(title = "CONNECTION", isDark = isDark) {
            Box {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { protocolMenuExpanded = true }
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Protocol",
                        style = MaterialTheme.typography.bodyLarge,
                        color = OnePalette.primaryText(isDark),
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = settings.preferredProtocol.displayName,
                        style = MaterialTheme.typography.bodyMedium,
                        color = OnePalette.secondaryText(isDark),
                    )
                    Icon(
                        imageVector = Icons.Rounded.ExpandMore,
                        contentDescription = null,
                        tint = OnePalette.tertiaryText(isDark),
                        modifier = Modifier.size(20.dp),
                    )
                }
                DropdownMenu(
                    expanded = protocolMenuExpanded,
                    onDismissRequest = { protocolMenuExpanded = false },
                ) {
                    VPNProtocol.entries.forEach { proto ->
                        DropdownMenuItem(
                            text = { Text(proto.displayName) },
                            trailingIcon = if (settings.preferredProtocol == proto) {
                                {
                                    Icon(
                                        imageVector = Icons.Rounded.Check,
                                        contentDescription = null,
                                        tint = OnePalette.teal(isDark),
                                    )
                                }
                            } else {
                                null
                            },
                            onClick = {
                                onSetPreferredProtocol(proto)
                                protocolMenuExpanded = false
                            },
                        )
                    }
                }
            }
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            SimpleToggleRow(
                title = "TLS Fragmentation",
                checked = settings.tlsFragmentation,
                isDark = isDark,
                onCheckedChange = onSetTlsFragmentation,
            )
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            SimpleToggleRow(
                title = "Reconnect on Network Change",
                checked = settings.autoHotSwap,
                isDark = isDark,
                onCheckedChange = onSetAutoHotSwap,
            )
        }

        // Optional Ad & Tracker Blocking (OFF by default)
        SettingsSection(
            title = "AD & TRACKER BLOCKING",
            footer = "Optional DNS-level filters adapted from One Browser (compact lists for low memory). HTTPS upgrades, pop-up blocking, and link tracker stripping (utm_, fbclid) run at the browser layer in One Browser and the browser extension.",
            isDark = isDark,
        ) {
            IconToggleRow(
                title = "Block Ads & Pop-up Domains",
                icon = Icons.Rounded.Block,
                topColor = Color(0xFFFF853D),
                bottomColor = Color(0xFFE64D24),
                checked = settings.blockAds,
                isDark = isDark,
                onCheckedChange = onSetBlockAds,
            )
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            IconToggleRow(
                title = "Block Trackers & Analytics",
                icon = Icons.Rounded.VisibilityOff,
                topColor = Color(0xFF57B8F5),
                bottomColor = Color(0xFF1F73D9),
                checked = settings.blockTrackers,
                isDark = isDark,
                onCheckedChange = onSetBlockTrackers,
            )
        }

        // Privacy & Security
        SettingsSection(title = "PRIVACY & SECURITY", isDark = isDark) {
            IconToggleRow(
                title = "Kill Switch",
                subtitle = "For a true OS-level kill switch, enable Block connections without VPN in Android settings",
                icon = Icons.Rounded.Lock,
                topColor = Color(0xFFFF6961),
                bottomColor = Color(0xFFFF3B30),
                checked = settings.killSwitch,
                isDark = isDark,
                onCheckedChange = onSetKillSwitch,
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable {
                        runCatching {
                            context.startActivity(
                                android.content.Intent(android.provider.Settings.ACTION_VPN_SETTINGS),
                            )
                        }
                    }
                    .padding(start = 60.dp, end = 16.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Open Android Always-on VPN Settings",
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.SemiBold,
                    color = OnePalette.teal(isDark),
                )
            }
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            IconToggleRow(
                title = "Post-Quantum Keys",
                subtitle = "Applies to Cloudflare WARP MASQUE routes (Tor uses onion encryption)",
                icon = Icons.Rounded.EnhancedEncryption,
                topColor = Color(0xFF7D7AFF),
                bottomColor = Color(0xFF5957D6),
                checked = settings.postQuantum,
                isDark = isDark,
                onCheckedChange = onSetPostQuantum,
            )
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            IconToggleRow(
                title = "Traffic Padding",
                subtitle = if (fullMaskActive) {
                    "Active automatically in Full Mask (~20–100%+ extra data)"
                } else {
                    "Adds dummy packets to hide timing (~20–100%+ extra data)"
                },
                icon = Icons.Rounded.GraphicEq,
                topColor = Color(0xFF57D1E3),
                bottomColor = Color(0xFF0A858F),
                checked = if (fullMaskActive) true else settings.trafficPadding,
                enabled = !fullMaskActive,
                isDark = isDark,
                onCheckedChange = onSetTrafficPadding,
            )
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            IconToggleRow(
                title = "Biometric App Lock",
                icon = Icons.Rounded.Fingerprint,
                topColor = Color(0xFF5CE37D),
                bottomColor = Color(0xFF29B54D),
                checked = settings.biometricLock,
                isDark = isDark,
                onCheckedChange = onSetBiometricLock,
            )
        }

        // Collapsible Advanced Options
        SettingsSection(title = "ADVANCED", isDark = isDark) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showAdvanced = !showAdvanced }
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Advanced Options",
                    style = MaterialTheme.typography.bodyLarge,
                    color = OnePalette.primaryText(isDark),
                    modifier = Modifier.weight(1f),
                )
                Icon(
                    imageVector = if (showAdvanced) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                    contentDescription = if (showAdvanced) "Collapse" else "Expand",
                    tint = OnePalette.secondaryText(isDark),
                )
            }
            AnimatedVisibility(visible = showAdvanced) {
                Column {
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = "Multi-Hop Routing",
                                style = MaterialTheme.typography.bodyLarge,
                                color = if (fullMaskActive) {
                                    OnePalette.primaryText(isDark)
                                } else {
                                    OnePalette.secondaryText(isDark)
                                },
                            )
                            Text(
                                text = if (fullMaskActive) {
                                    "Full Mask relay hardening & PQ padding (2-hop chains run via Desktop Core)"
                                } else {
                                    "Available in Full Mask mode only"
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.secondaryText(isDark),
                            )
                        }
                        OneSwitch(
                            checked = settings.multiHop && fullMaskActive,
                            enabled = fullMaskActive,
                            isDark = isDark,
                            onCheckedChange = onSetMultiHop,
                        )
                    }
                }
            }
        }

        Text(
            text = "One VPN ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}) · Non-GPL Core · Zero-Server Free",
            style = MaterialTheme.typography.bodySmall,
            color = OnePalette.secondaryText(isDark),
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 8.dp),
        )

        Spacer(modifier = Modifier.height(8.dp))
    }
}

@Composable
private fun SettingsSection(
    title: String,
    isDark: Boolean,
    footer: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = OnePalette.secondaryText(isDark),
            modifier = Modifier.padding(horizontal = 6.dp),
        )
        GlassCard(isDark = isDark, cornerRadius = 22.dp, content = content)
        if (footer != null) {
            Text(
                text = footer,
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
        }
    }
}

@Composable
private fun SimpleToggleRow(
    title: String,
    checked: Boolean,
    isDark: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.bodyLarge,
            color = OnePalette.primaryText(isDark),
            modifier = Modifier.weight(1f),
        )
        OneSwitch(checked = checked, onCheckedChange = onCheckedChange, isDark = isDark)
    }
}

@Composable
private fun IconToggleRow(
    title: String,
    icon: ImageVector,
    topColor: Color,
    bottomColor: Color,
    checked: Boolean,
    isDark: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null,
    enabled: Boolean = true,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        GradientIconBadge(
            icon = icon,
            topColor = topColor,
            bottomColor = bottomColor,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyLarge,
                color = OnePalette.primaryText(isDark),
            )
            if (subtitle != null) {
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.secondaryText(isDark),
                )
            }
        }
        OneSwitch(
            checked = checked,
            enabled = enabled,
            isDark = isDark,
            onCheckedChange = onCheckedChange,
        )
    }
}
