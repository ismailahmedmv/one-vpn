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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.onevpn.BuildConfig
import app.onevpn.data.AndroidKeystoreProfileSecretStore
import app.onevpn.data.FirebaseAnonymousAuthService
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.VPNProtocol
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.GradientIconBadge
import app.onevpn.ui.theme.OnePalette
import app.onevpn.ui.theme.OneSegmentedControl
import app.onevpn.ui.theme.OneSwitch
import app.onevpn.ui.theme.toggleRow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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

    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    val firebaseService = remember(context) {
        FirebaseAnonymousAuthService(AndroidKeystoreProfileSecretStore(context))
    }
    var firebaseUid by remember { mutableStateOf(firebaseService.currentSession?.uid) }
    var firebaseBusy by remember { mutableStateOf(false) }
    var firebaseError by remember { mutableStateOf<String?>(null) }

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
            modifier = Modifier.padding(top = 4.dp).semantics { heading() },
        )

        // Account (clean; cloud session hidden when Firebase isn't configured)
        SettingsSection(
            title = "ACCOUNT",
            footer = "Free forever. No email, phone number, or browsing logs.",
            isDark = isDark,
        ) {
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
                    Text(
                        text = "A random local ID — no email or account needed.",
                        style = MaterialTheme.typography.bodySmall,
                        color = OnePalette.secondaryText(isDark),
                    )
                }
                TextButton(onClick = onRegenerateId) {
                    Text("New ID", color = OnePalette.teal(isDark), fontWeight = FontWeight.SemiBold)
                }
            }
            if (firebaseService.isConfigured) {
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
                        if (firebaseUid != null) {
                            Text(
                                text = "Connected · ${firebaseUid!!.take(8)}…",
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.secondaryText(isDark),
                            )
                        }
                    }
                    if (firebaseUid != null) {
                        TextButton(onClick = {
                            firebaseService.signOut()
                            firebaseUid = null
                        }) {
                            Text("Sign Out", color = OnePalette.teal(isDark), fontWeight = FontWeight.SemiBold)
                        }
                    } else {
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
                        color = OnePalette.dangerText(isDark),
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp),
                    )
                }
            }
        }

        // Everyday: Appearance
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

        // Everyday: Block ads & trackers
        SettingsSection(title = "BLOCK ADS & TRACKERS", isDark = isDark) {
            IconToggleRow(
                title = "Block ads & pop-ups",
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
                title = "Block trackers & analytics",
                icon = Icons.Rounded.VisibilityOff,
                topColor = Color(0xFF57B8F5),
                bottomColor = Color(0xFF1F73D9),
                checked = settings.blockTrackers,
                isDark = isDark,
                onCheckedChange = onSetBlockTrackers,
            )
        }

        // Everyday: Privacy & Security (Kill switch + App lock)
        SettingsSection(title = "PRIVACY & SECURITY", isDark = isDark) {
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
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                GradientIconBadge(
                    icon = Icons.Rounded.Lock,
                    topColor = Color(0xFFFF6961),
                    bottomColor = Color(0xFFFF3B30),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = "Block internet if VPN drops",
                        style = MaterialTheme.typography.bodyLarge,
                        color = OnePalette.primaryText(isDark),
                    )
                    Text(
                        text = "Open Android settings to turn on Always-on VPN",
                        style = MaterialTheme.typography.bodySmall,
                        color = OnePalette.teal(isDark),
                        fontWeight = FontWeight.Medium,
                    )
                }
                Icon(
                    imageVector = Icons.Rounded.ChevronRight,
                    contentDescription = null,
                    tint = OnePalette.tertiaryText(isDark),
                )
            }
            HorizontalDivider(
                color = OnePalette.dividerColor(isDark),
                modifier = Modifier.padding(start = 60.dp),
            )
            IconToggleRow(
                title = "App lock",
                icon = Icons.Rounded.Fingerprint,
                topColor = Color(0xFF5CE37D),
                bottomColor = Color(0xFF29B54D),
                checked = settings.biometricLock,
                isDark = isDark,
                onCheckedChange = onSetBiometricLock,
            )
        }

        // Collapsible Advanced Section (all technical controls live here)
        SettingsSection(title = "ADVANCED", isDark = isDark) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showAdvanced = !showAdvanced }
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Advanced settings",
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
                    // Protocol picker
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
                            NoLongScreenshots()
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
                        title = "Help connect on restricted networks",
                        checked = settings.tlsFragmentation,
                        isDark = isDark,
                        onCheckedChange = onSetTlsFragmentation,
                    )
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    SimpleToggleRow(
                        title = "Reconnect on network change",
                        checked = settings.autoHotSwap,
                        isDark = isDark,
                        onCheckedChange = onSetAutoHotSwap,
                    )
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    IconToggleRow(
                        title = "Future-proof encryption",
                        subtitle = "Uses post-quantum keys on Fast routes",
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
                        title = "Hide traffic patterns (uses more data)",
                        subtitle = if (fullMaskActive) {
                            "Always on in Private mode"
                        } else {
                            "Adds padding packets to mask timing"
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
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .toggleRow(settings.multiHop && fullMaskActive, fullMaskActive, onSetMultiHop)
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
                                    "Extra relay protection in Private mode"
                                } else {
                                    "Available in Private mode only"
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.secondaryText(isDark),
                            )
                        }
                        OneSwitch(
                            checked = settings.multiHop && fullMaskActive,
                            enabled = fullMaskActive,
                            isDark = isDark,
                        )
                    }
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    SimpleToggleRow(
                        title = "App-level kill switch",
                        checked = settings.killSwitch,
                        isDark = isDark,
                        onCheckedChange = onSetKillSwitch,
                    )
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    Text(
                        text = "DNS PROVIDER",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = OnePalette.secondaryText(isDark),
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
                    )
                    DNSProvider.entries.forEachIndexed { index, provider ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .selectable(settings.dnsProvider == provider, role = Role.RadioButton) {
                                    onSetDnsProvider(provider)
                                }
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = provider.displayName,
                                    style = MaterialTheme.typography.bodyMedium,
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
                                    contentDescription = null,
                                    tint = OnePalette.teal(isDark),
                                    modifier = Modifier.size(18.dp),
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
            }
        }

        Text(
            text = "One VPN ${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_NUMBER})",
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
            modifier = Modifier.padding(horizontal = 6.dp).semantics { heading() },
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
            .toggleRow(checked, onChange = onCheckedChange)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.bodyLarge,
            color = OnePalette.primaryText(isDark),
            modifier = Modifier.weight(1f),
        )
        OneSwitch(checked = checked, isDark = isDark)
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
            .toggleRow(checked, enabled, onCheckedChange)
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
        )
    }
}
