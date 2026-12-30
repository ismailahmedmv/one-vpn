package app.onevpn.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material.icons.rounded.VpnLock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.onevpn.data.ProtocolParser
import app.onevpn.data.ServerCatalog
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.ImportedProfile
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.GradientIconBadge
import app.onevpn.ui.theme.OnePalette

private val BRIDGE_ROUTE_IDS = setOf("hybrid-warp-tor", "tor-webtunnel-cn", "tor-snowflake-cn")

private fun countryCodeToFlag(countryCode: String): String {
    val cc = countryCode.trim().uppercase()
    if (cc.length != 2 || cc.any { it !in 'A'..'Z' }) return "\uD83C\uDF10"
    val first = Character.toChars(0x1F1E6 + (cc[0] - 'A'))
    val second = Character.toChars(0x1F1E6 + (cc[1] - 'A'))
    return String(first) + String(second)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServersScreen(
    settings: SettingsSnapshot,
    catalog: ServerCatalog,
    isDark: Boolean,
    onSelectRoute: (String) -> Unit,
    onAddProfile: (ImportedProfile) -> Unit,
    onRemoveProfile: (ImportedProfile) -> Unit,
) {
    var searchQuery by remember { mutableStateOf("") }
    var showingImport by remember { mutableStateOf(false) }
    var showBridges by remember { mutableStateOf(settings.selectedRouteId in BRIDGE_ROUTE_IDS) }
    var showMyServer by remember { mutableStateOf(settings.customProfiles.isNotEmpty()) }
    var profilePendingDelete by remember { mutableStateOf<ImportedProfile?>(null) }

    val query = searchQuery.trim().lowercase()
    val fastestServers = remember(catalog.servers, query) {
        val base = catalog.servers.filter {
            !it.id.startsWith("tor-exit-") && it.id !in BRIDGE_ROUTE_IDS
        }
        if (query.isEmpty()) base
        else base.filter {
            it.name.lowercase().contains(query) || it.city.lowercase().contains(query)
        }
    }
    val bridgeServers = remember(catalog.servers, query) {
        val base = catalog.servers.filter { it.id in BRIDGE_ROUTE_IDS }
        if (query.isEmpty()) base
        else base.filter {
            it.name.lowercase().contains(query) || it.city.lowercase().contains(query)
        }
    }
    val countryServers = remember(catalog.servers, query) {
        val base = catalog.servers.filter { it.id.startsWith("tor-exit-") }
        if (query.isEmpty()) base
        else base.filter {
            it.name.lowercase().contains(query) ||
                it.countryCode.lowercase().contains(query) ||
                it.city.lowercase().contains(query)
        }
    }
    val filteredProfiles = remember(settings.customProfiles, query) {
        if (query.isEmpty()) settings.customProfiles
        else settings.customProfiles.filter {
            it.name.lowercase().contains(query) || it.host.lowercase().contains(query)
        }
    }

    val hasAnyResults = fastestServers.isNotEmpty() ||
        bridgeServers.isNotEmpty() ||
        countryServers.isNotEmpty() ||
        filteredProfiles.isNotEmpty()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (isDark) OnePalette.DarkBackground else OnePalette.LightGroupedBackground)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = "Servers",
                style = MaterialTheme.typography.headlineLarge,
                fontWeight = FontWeight.Bold,
                color = OnePalette.primaryText(isDark),
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            IconButton(onClick = { showingImport = true }) {
                Icon(
                    imageVector = Icons.Rounded.Add,
                    contentDescription = "Import config",
                    tint = OnePalette.teal(isDark),
                )
            }
        }

        OutlinedTextField(
            value = searchQuery,
            onValueChange = { searchQuery = it },
            placeholder = { Text("Search locations") },
            leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
            trailingIcon = {
                if (searchQuery.isNotEmpty()) {
                    IconButton(onClick = { searchQuery = "" }) {
                        Icon(Icons.Rounded.Close, contentDescription = "Clear")
                    }
                }
            },
            singleLine = true,
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth(),
        )

        if (query.isNotEmpty() && !hasAnyResults) {
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                Text(
                    text = "No results for \"$searchQuery\"",
                    style = MaterialTheme.typography.bodyMedium,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(16.dp),
                )
            }
        }

        // Fastest (automatic location)
        if (fastestServers.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "FASTEST (AUTOMATIC LOCATION)",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
                GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                    fastestServers.forEachIndexed { index, node ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .selectable(settings.selectedRouteId == node.id, role = Role.RadioButton) { onSelectRoute(node.id) }
                                .padding(horizontal = 16.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            RouteBadgeForId(routeId = node.id, size = 32)
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = if (node.id == "auto-stealth-cn") "Automatic (recommended)" else node.name,
                                    style = MaterialTheme.typography.bodyLarge,
                                    fontWeight = FontWeight.Medium,
                                    color = OnePalette.primaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = node.city,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = OnePalette.secondaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (settings.selectedRouteId == node.id) {
                                Icon(
                                    imageVector = Icons.Rounded.Check,
                                    contentDescription = null,
                                    tint = OnePalette.teal(isDark),
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }
                        if (index < fastestServers.lastIndex) {
                            HorizontalDivider(
                                color = OnePalette.dividerColor(isDark),
                                modifier = Modifier.padding(start = 60.dp),
                            )
                        }
                    }
                }
                Text(
                    text = "Location is picked for you.",
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
            }
        }

        // Choose a country (slower)
        if (countryServers.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "CHOOSE A COUNTRY (SLOWER)",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
                GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                    countryServers.forEachIndexed { index, node ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .selectable(settings.selectedRouteId == node.id, role = Role.RadioButton) { onSelectRoute(node.id) }
                                .padding(horizontal = 16.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                text = countryCodeToFlag(node.countryCode),
                                style = MaterialTheme.typography.titleLarge,
                                modifier = Modifier.clearAndSetSemantics {}, // the country is named next to it
                            )
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = node.name,
                                    style = MaterialTheme.typography.bodyLarge,
                                    fontWeight = FontWeight.Medium,
                                    color = OnePalette.primaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = node.city,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = OnePalette.secondaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (settings.selectedRouteId == node.id) {
                                Icon(
                                    imageVector = Icons.Rounded.Check,
                                    contentDescription = null,
                                    tint = OnePalette.teal(isDark),
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }
                        if (index < countryServers.lastIndex) {
                            HorizontalDivider(
                                color = OnePalette.dividerColor(isDark),
                                modifier = Modifier.padding(start = 52.dp),
                            )
                        }
                    }
                }
                Text(
                    text = "Slower; some sites may ask you to prove you're human.",
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
            }
        }

        // Trouble connecting? (collapsible bridge routes)
        if (bridgeServers.isNotEmpty()) {
            val bridgesExpanded = showBridges || query.isNotEmpty()
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showBridges = !showBridges }
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Trouble connecting?",
                        style = MaterialTheme.typography.bodyLarge,
                        fontWeight = FontWeight.Medium,
                        color = OnePalette.primaryText(isDark),
                        modifier = Modifier.weight(1f),
                    )
                    Icon(
                        imageVector = if (bridgesExpanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                        contentDescription = if (bridgesExpanded) "Collapse" else "Expand",
                        tint = OnePalette.secondaryText(isDark),
                    )
                }
                AnimatedVisibility(visible = bridgesExpanded) {
                    Column {
                        HorizontalDivider(
                            color = OnePalette.dividerColor(isDark),
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                        bridgeServers.forEachIndexed { index, node ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .selectable(settings.selectedRouteId == node.id, role = Role.RadioButton) { onSelectRoute(node.id) }
                                    .padding(horizontal = 16.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                RouteBadgeForId(routeId = node.id, size = 32)
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = node.name,
                                        style = MaterialTheme.typography.bodyLarge,
                                        fontWeight = FontWeight.Medium,
                                        color = OnePalette.primaryText(isDark),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = node.city,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = OnePalette.secondaryText(isDark),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (settings.selectedRouteId == node.id) {
                                    Icon(
                                        imageVector = Icons.Rounded.Check,
                                        contentDescription = null,
                                        tint = OnePalette.teal(isDark),
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                            }
                            if (index < bridgeServers.lastIndex) {
                                HorizontalDivider(
                                    color = OnePalette.dividerColor(isDark),
                                    modifier = Modifier.padding(start = 60.dp),
                                )
                            }
                        }
                    }
                }
            }
        }

        // My own server (collapsed by default unless user has configs or is searching)
        if (query.isEmpty() || filteredProfiles.isNotEmpty()) {
            val myServerExpanded = showMyServer || query.isNotEmpty()
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showMyServer = !showMyServer }
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "My own server",
                        style = MaterialTheme.typography.bodyLarge,
                        fontWeight = FontWeight.Medium,
                        color = OnePalette.primaryText(isDark),
                        modifier = Modifier.weight(1f),
                    )
                    Icon(
                        imageVector = if (myServerExpanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                        contentDescription = if (myServerExpanded) "Collapse" else "Expand",
                        tint = OnePalette.secondaryText(isDark),
                    )
                }
                AnimatedVisibility(visible = myServerExpanded) {
                    Column {
                        HorizontalDivider(
                            color = OnePalette.dividerColor(isDark),
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                        if (filteredProfiles.isEmpty()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { showingImport = true }
                                    .padding(horizontal = 16.dp, vertical = 16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = "Import a config from your VPN provider",
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.Medium,
                                    color = OnePalette.teal(isDark),
                                )
                            }
                        } else {
                            filteredProfiles.forEachIndexed { index, profile ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .selectable(settings.selectedRouteId == profile.id, role = Role.RadioButton) { onSelectRoute(profile.id) }
                                        .padding(horizontal = 16.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    GradientIconBadge(
                                        icon = Icons.Rounded.VpnLock,
                                        topColor = OnePalette.teal(isDark),
                                        bottomColor = OnePalette.TealLight,
                                        size = 32.dp,
                                    )
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        Text(
                                            text = profile.name,
                                            style = MaterialTheme.typography.bodyLarge,
                                            fontWeight = FontWeight.Medium,
                                            color = OnePalette.primaryText(isDark),
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = "${profile.host}:${profile.port}",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = OnePalette.secondaryText(isDark),
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (settings.selectedRouteId == profile.id) {
                                        Icon(
                                            imageVector = Icons.Rounded.Check,
                                            contentDescription = null,
                                            tint = OnePalette.teal(isDark),
                                            modifier = Modifier.size(20.dp),
                                        )
                                    }
                                    IconButton(onClick = { profilePendingDelete = profile }) {
                                        Icon(
                                            imageVector = Icons.Rounded.Close,
                                            contentDescription = "Remove ${profile.name}",
                                            tint = OnePalette.tertiaryText(isDark),
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                }
                                if (index < filteredProfiles.lastIndex) {
                                    HorizontalDivider(
                                        color = OnePalette.dividerColor(isDark),
                                        modifier = Modifier.padding(start = 60.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        Spacer(modifier = Modifier.height(12.dp))
    }

    profilePendingDelete?.let { profile ->
        AlertDialog(
            onDismissRequest = { profilePendingDelete = null },
            title = { Text("Remove server?") },
            text = { Text("Remove \"${profile.name}\" from your saved servers?") },
            confirmButton = {
                TextButton(
                    onClick = {
                        onRemoveProfile(profile)
                        profilePendingDelete = null
                    },
                ) {
                    Text("Remove", color = OnePalette.dangerText(isDark))
                }
            },
            dismissButton = {
                TextButton(onClick = { profilePendingDelete = null }) {
                    Text("Cancel")
                }
            },
        )
    }

    if (showingImport) {
        ImportProfileModalSheet(
            isDark = isDark,
            onDismiss = { showingImport = false },
            onImported = { profile ->
                onAddProfile(profile)
                showingImport = false
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ImportProfileModalSheet(
    isDark: Boolean,
    onDismiss: () -> Unit,
    onImported: (ImportedProfile) -> Unit,
) {
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var rawInput by remember { mutableStateOf("") }
    var showPasteBox by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var showingQrScanner by remember { mutableStateOf(false) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            coroutineScope.launch {
                val result = withContext(Dispatchers.IO) {
                    runCatching {
                        context.contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
                    }
                }
                result.onSuccess { text ->
                    if (text != null) {
                        rawInput = text
                        showPasteBox = true
                        errorMessage = null
                    } else {
                        errorMessage = "Could not read selected file."
                    }
                }.onFailure { e ->
                    errorMessage = "Could not read file: ${e.message ?: "unknown error"}"
                }
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
    ) {
        NoLongScreenshots()
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = "Import server config",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = OnePalette.primaryText(isDark),
            )

            Text(
                text = "Import a config from your VPN provider.",
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
            )

            FilledTonalButton(
                onClick = { showingQrScanner = true },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(Icons.Rounded.QrCodeScanner, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Scan QR Code")
            }

            FilledTonalButton(
                onClick = { filePicker.launch(arrayOf("*/*")) },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(Icons.Rounded.UploadFile, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Choose File")
            }

            TextButton(
                onClick = { showPasteBox = !showPasteBox },
                modifier = Modifier.align(Alignment.Start),
            ) {
                Text(if (showPasteBox) "Hide pasted text" else "Paste text instead")
            }

            AnimatedVisibility(visible = showPasteBox) {
                OutlinedTextField(
                    value = rawInput,
                    onValueChange = {
                        rawInput = it
                        errorMessage = null
                    },
                    label = { Text("Server config") },
                    placeholder = { Text("Paste your config text here") },
                    textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                    minLines = 5,
                    maxLines = 8,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            if (errorMessage != null) {
                Text(
                    text = errorMessage.orEmpty(),
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.dangerText(isDark),
                )
            }

            if (showingQrScanner) {
                QrScannerDialog(
                    onDismiss = { showingQrScanner = false },
                    onScanned = { scanned ->
                        showingQrScanner = false
                        rawInput = scanned
                        try {
                            val parsed = ProtocolParser.parse(scanned)
                            onImported(parsed)
                        } catch (e: Exception) {
                            showPasteBox = true
                            errorMessage = e.message ?: "Invalid QR profile."
                        }
                    },
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onDismiss) {
                    Text("Cancel")
                }
                if (showPasteBox) {
                    Spacer(modifier = Modifier.width(8.dp))
                    Button(
                        enabled = rawInput.trim().isNotEmpty(),
                        onClick = {
                            try {
                                val parsed = ProtocolParser.parse(rawInput)
                                onImported(parsed)
                            } catch (e: Exception) {
                                errorMessage = e.message ?: "Unable to parse config."
                            }
                        },
                    ) {
                        Text("Add")
                    }
                }
            }
        }
    }
}
