package app.onevpn.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toBitmap
import app.onevpn.data.InstalledAppsRepository
import app.onevpn.data.RoutingRules
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.InstalledAppInfo
import app.onevpn.model.SplitTunnelMode
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.OnePalette
import app.onevpn.ui.theme.OneSegmentedControl
import app.onevpn.ui.theme.OneSwitch
import app.onevpn.ui.theme.toggleRow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SplitTunnelScreen(
    settings: SettingsSnapshot,
    routingRules: RoutingRules,
    isDark: Boolean,
    onSetSplitMode: (SplitTunnelMode) -> Unit,
    onSetRegionalDirect: (Boolean) -> Unit,
    onSetLanBypass: (Boolean) -> Unit,
    onToggleAppPackage: (String) -> Unit,
    onAddCustomRule: (String) -> Unit,
    onRemoveCustomRule: (String) -> Unit,
) {
    val context = LocalContext.current
    var installedApps by remember { mutableStateOf<List<InstalledAppInfo>>(emptyList()) }
    var appsLoaded by remember { mutableStateOf(false) }
    var showAppPicker by remember { mutableStateOf(false) }
    var openedForEmptyInclude by remember { mutableStateOf(false) }
    var showAdvancedRules by remember { mutableStateOf(settings.customRules.isNotEmpty()) }
    var appSearch by remember { mutableStateOf("") }
    var newRule by remember { mutableStateOf("") }
    var ruleError by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        installedApps = InstalledAppsRepository.loadLaunchableApps(context)
        appsLoaded = true
    }

    val appsByPackage = remember(installedApps) {
        installedApps.associateBy { it.packageName }
    }
    val selectedEntries = remember(settings.selectedAppPackages, appsByPackage) {
        settings.selectedAppPackages.sorted().map { pkg ->
            appsByPackage[pkg] ?: InstalledAppInfo(
                packageName = pkg,
                label = pkg,
                isSystemApp = false,
            )
        }
    }

    val query = appSearch.trim().lowercase()
    val filteredApps = remember(installedApps, query) {
        if (query.isEmpty()) installedApps
        else installedApps.filter {
            it.label.lowercase().contains(query) || it.packageName.lowercase().contains(query)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (isDark) OnePalette.DarkBackground else OnePalette.LightGroupedBackground)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(
            text = "Apps & exceptions",
            style = MaterialTheme.typography.headlineLarge,
            fontWeight = FontWeight.Bold,
            color = OnePalette.primaryText(isDark),
            modifier = Modifier.padding(top = 4.dp).semantics { heading() },
        )

        OneSegmentedControl(
            options = listOf("All except…", "Only these"),
            selectedIndex = SplitTunnelMode.entries.indexOf(settings.splitMode),
            isDark = isDark,
            onSelect = { idx ->
                val mode = SplitTunnelMode.entries[idx]
                onSetSplitMode(mode)
                if (mode == SplitTunnelMode.INCLUDE && settings.includedAppPackages.isEmpty()) {
                    appSearch = ""
                    openedForEmptyInclude = true
                    showAppPicker = true
                }
            },
        )

        // Presets section
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = "PRESETS",
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                PresetToggleRow(
                    title = "Local sites skip the VPN",
                    subtitle = "Faster banking and streaming at home",
                    checked = settings.regionalDirectBypass,
                    isDark = isDark,
                    onCheckedChange = onSetRegionalDirect,
                )
                HorizontalDivider(
                    color = OnePalette.dividerColor(isDark),
                    modifier = Modifier.padding(horizontal = 16.dp),
                )
                PresetToggleRow(
                    title = "Allow local devices",
                    subtitle = "Printers, casting, and smart-home devices",
                    checked = settings.lanBypass,
                    isDark = isDark,
                    onCheckedChange = onSetLanBypass,
                )
            }
            Text(
                text = if (settings.splitMode == SplitTunnelMode.EXCLUDE) {
                    "Protect all apps except the ones you choose below."
                } else {
                    "Protect only the apps you choose below."
                },
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
        }

        // Selected Applications section (zero prefilled apps)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = if (settings.splitMode == SplitTunnelMode.EXCLUDE) {
                        "EXCEPTIONS"
                    } else {
                        "PROTECTED APPS"
                    },
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = OnePalette.secondaryText(isDark),
                )
                TextButton(
                    onClick = {
                        appSearch = ""
                        showAppPicker = true
                    },
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Add,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(modifier = Modifier.width(4.dp))
                    Text("Add App")
                }
            }

            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                if (selectedEntries.isEmpty()) {
                    Text(
                        text = if (settings.splitMode == SplitTunnelMode.EXCLUDE) {
                            "All apps are protected. Tap Add App to let an app skip the VPN."
                        } else {
                            "Tap Add App to choose which apps should use the VPN."
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = OnePalette.secondaryText(isDark),
                        modifier = Modifier.padding(16.dp),
                    )
                } else {
                    selectedEntries.forEachIndexed { index, app ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            RealAppIconOrBadge(label = app.label, packageName = app.packageName)
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = app.label,
                                    style = MaterialTheme.typography.bodyLarge,
                                    color = OnePalette.primaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (app.label == app.packageName) {
                                    Text(
                                        text = app.packageName,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = OnePalette.secondaryText(isDark),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            IconButton(onClick = { onToggleAppPackage(app.packageName) }) {
                                Icon(
                                    imageVector = Icons.Rounded.Close,
                                    contentDescription = "Remove ${app.label}",
                                    tint = OnePalette.tertiaryText(isDark),
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                        if (index < selectedEntries.lastIndex) {
                            HorizontalDivider(
                                color = OnePalette.dividerColor(isDark),
                                modifier = Modifier.padding(start = 60.dp),
                            )
                        }
                    }
                }
            }
            Text(
                text = "Changes apply right away.",
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
        }

        // Collapsible Advanced: Domains & IP addresses
        GlassCard(isDark = isDark, cornerRadius = 22.dp) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showAdvancedRules = !showAdvancedRules }
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Advanced",
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                    color = OnePalette.primaryText(isDark),
                    modifier = Modifier.weight(1f),
                )
                Icon(
                    imageVector = if (showAdvancedRules) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                    contentDescription = if (showAdvancedRules) "Collapse" else "Expand",
                    tint = OnePalette.secondaryText(isDark),
                )
            }
            AnimatedVisibility(visible = showAdvancedRules) {
                Column {
                    HorizontalDivider(
                        color = OnePalette.dividerColor(isDark),
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                    Text(
                        text = "WEBSITES & IP ADDRESSES",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = OnePalette.secondaryText(isDark),
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
                    )
                    settings.customRules.forEachIndexed { index, rule ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = rule,
                                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                                color = OnePalette.primaryText(isDark),
                                modifier = Modifier.weight(1f),
                            )
                            IconButton(onClick = { onRemoveCustomRule(rule) }) {
                                Icon(
                                    imageVector = Icons.Rounded.Close,
                                    contentDescription = "Remove $rule",
                                    tint = OnePalette.tertiaryText(isDark),
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                        if (index < settings.customRules.lastIndex) {
                            HorizontalDivider(
                                color = OnePalette.dividerColor(isDark),
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        OutlinedTextField(
                            value = newRule,
                            onValueChange = {
                                newRule = it
                                ruleError = null
                            },
                            placeholder = { Text("Website or address, e.g. example.com") },
                            isError = ruleError != null,
                            singleLine = true,
                            shape = RoundedCornerShape(14.dp),
                            modifier = Modifier.weight(1f),
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Button(
                            onClick = {
                                if (RoutingRules.isValidRule(newRule)) {
                                    onAddCustomRule(newRule)
                                    newRule = ""
                                    ruleError = null
                                } else {
                                    ruleError = "Enter a valid website or IP address, e.g. example.com."
                                }
                            },
                            enabled = newRule.trim().isNotEmpty(),
                        ) {
                            Text("Add")
                        }
                    }
                    ruleError?.let { err ->
                        Text(
                            text = err,
                            style = MaterialTheme.typography.bodySmall,
                            color = OnePalette.dangerText(isDark),
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                        )
                    }
                }
            }
        }

        Spacer(modifier = Modifier.height(12.dp))
    }

    fun closeAppPicker() {
        showAppPicker = false
        if (openedForEmptyInclude && settings.splitMode == SplitTunnelMode.INCLUDE && settings.includedAppPackages.isEmpty()) {
            onSetSplitMode(SplitTunnelMode.EXCLUDE)
        }
        openedForEmptyInclude = false
    }

    if (showAppPicker) {
        ModalBottomSheet(
            onDismissRequest = ::closeAppPicker,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        ) {
            NoLongScreenshots()
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (settings.splitMode == SplitTunnelMode.EXCLUDE) {
                            "Skip VPN for app"
                        } else {
                            "Protect app"
                        },
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = OnePalette.primaryText(isDark),
                    )
                    TextButton(onClick = ::closeAppPicker) {
                        Text("Done")
                    }
                }

                OutlinedTextField(
                    value = appSearch,
                    onValueChange = { appSearch = it },
                    placeholder = { Text("Search installed apps") },
                    leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                    trailingIcon = {
                        if (appSearch.isNotEmpty()) {
                            IconButton(onClick = { appSearch = "" }) {
                                Icon(Icons.Rounded.Close, contentDescription = "Clear")
                            }
                        }
                    },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth(),
                )

                if (!appsLoaded) {
                    Text(
                        text = "Loading installed apps…",
                        style = MaterialTheme.typography.bodyMedium,
                        color = OnePalette.secondaryText(isDark),
                        modifier = Modifier.padding(vertical = 16.dp),
                    )
                } else if (filteredApps.isEmpty()) {
                    Text(
                        text = "No matching installed apps found.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = OnePalette.secondaryText(isDark),
                        modifier = Modifier.padding(vertical = 16.dp),
                    )
                } else {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 420.dp),
                    ) {
                        itemsIndexed(
                            items = filteredApps,
                            key = { _, app -> app.packageName },
                        ) { index, app ->
                            val isSelected = app.packageName in settings.selectedAppPackages
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .toggleRow(isSelected) { onToggleAppPackage(app.packageName) }
                                    .padding(vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                RealAppIconOrBadge(label = app.label, packageName = app.packageName)
                                Text(
                                    text = app.label,
                                    style = MaterialTheme.typography.bodyLarge,
                                    color = OnePalette.primaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                OneSwitch(
                                    checked = isSelected,
                                    isDark = isDark,
                                )
                            }
                            if (index < filteredApps.lastIndex) {
                                HorizontalDivider(
                                    color = OnePalette.dividerColor(isDark),
                                    modifier = Modifier.padding(start = 44.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PresetToggleRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    isDark: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .toggleRow(checked, onChange = onCheckedChange)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyLarge,
                color = OnePalette.primaryText(isDark),
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
            )
        }
        OneSwitch(checked = checked, isDark = isDark)
    }
}

@Composable
private fun RealAppIconOrBadge(label: String, packageName: String) {
    val context = LocalContext.current
    val iconBitmap: ImageBitmap? by produceState<ImageBitmap?>(initialValue = null, key1 = packageName) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val drawable = context.packageManager.getApplicationIcon(packageName)
                drawable.toBitmap(width = 96, height = 96).asImageBitmap()
            }.getOrNull()
        }
    }
    val bitmap = iconBitmap
    if (bitmap != null) {
        Image(
            bitmap = bitmap,
            contentDescription = null, // the name is next to it
            modifier = Modifier
                .size(32.dp)
                .clip(RoundedCornerShape(9.dp)),
        )
    } else {
        AppLetterBadge(label = label, packageName = packageName)
    }
}

@Composable
private fun AppLetterBadge(label: String, packageName: String) {
    val palette = listOf(
        Color(0xFF4CD964) to Color(0xFF24B043),
        Color(0xFF3DA2FF) to Color(0xFF0066DD),
        Color(0xFFFF8F40) to Color(0xFFF05118),
        Color(0xFF818CF8) to Color(0xFF4F46E5),
        Color(0xFF26B3C4) to Color(0xFF0A7A85),
        Color(0xFFF56040) to Color(0xFFC13584),
    )
    val (top, bottom) = palette[(packageName.hashCode() and Int.MAX_VALUE) % palette.size]
    val initial = label.firstOrNull()?.uppercaseChar()?.toString() ?: "A"
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(Brush.linearGradient(listOf(top, bottom))),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = initial,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.Bold,
            color = Color.White,
        )
    }
}
