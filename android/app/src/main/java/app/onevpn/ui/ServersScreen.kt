package app.onevpn.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material.icons.rounded.VpnLock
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
import androidx.compose.runtime.setValue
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

    val query = searchQuery.trim().lowercase()
    val filteredServers = remember(catalog.servers, query) {
        val base = catalog.servers.filter { !it.id.startsWith("tor-exit-") }
        if (query.isEmpty()) base
        else base.filter {
            it.name.lowercase().contains(query) || it.city.lowercase().contains(query)
        }
    }
    val filteredTorExitCountries = remember(catalog.servers, query) {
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
            )
            IconButton(onClick = { showingImport = true }) {
                Icon(
                    imageVector = Icons.Rounded.Add,
                    contentDescription = "Import profile",
                    tint = OnePalette.teal(isDark),
                )
            }
        }

        OutlinedTextField(
            value = searchQuery,
            onValueChange = { searchQuery = it },
            placeholder = { Text("Search routes") },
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

        // Zero-Server Free routes section
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = "ZERO-SERVER FREE (FASTEST)",
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                filteredServers.forEachIndexed { index, node ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelectRoute(node.id) }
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
                                contentDescription = "Selected",
                                tint = OnePalette.teal(isDark),
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                    if (index < filteredServers.lastIndex) {
                        HorizontalDivider(
                            color = OnePalette.dividerColor(isDark),
                            modifier = Modifier.padding(start = 60.dp),
                        )
                    }
                }
            }
            Text(
                text = "No paid server required. Automatic uses Cloudflare WARP MASQUE (anycast nearest edge) or Tor bridges when restricted.",
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
        }

        if (filteredTorExitCountries.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "FREE EXIT COUNTRIES (TOR)",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
                GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                    filteredTorExitCountries.forEachIndexed { index, node ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onSelectRoute(node.id) }
                                .padding(horizontal = 16.dp, vertical = 13.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                text = countryCodeToFlag(node.countryCode),
                                style = MaterialTheme.typography.titleLarge,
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
                                    contentDescription = "Selected",
                                    tint = OnePalette.teal(isDark),
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }
                        if (index < filteredTorExitCountries.lastIndex) {
                            HorizontalDivider(
                                color = OnePalette.dividerColor(isDark),
                                modifier = Modifier.padding(start = 52.dp),
                            )
                        }
                    }
                }
                Text(
                    text = "Free country routing via embedded Arti Tor exit relays (slower speeds and more CAPTCHAs than Cloudflare WARP).",
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.secondaryText(isDark),
                    modifier = Modifier.padding(horizontal = 6.dp),
                )
            }
        }

        // My Profiles section
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = "MY PROFILES",
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = OnePalette.secondaryText(isDark),
                modifier = Modifier.padding(horizontal = 6.dp),
            )
            GlassCard(isDark = isDark, cornerRadius = 22.dp) {
                if (filteredProfiles.isEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showingImport = true }
                            .padding(horizontal = 16.dp, vertical = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "Import .ovpn, WireGuard, vless://, or hysteria2://…",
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
                                .clickable { onSelectRoute(profile.id) }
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
                                    text = "${profile.vpnProtocol.displayName} · ${profile.host}:${profile.port}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = OnePalette.secondaryText(isDark),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (settings.selectedRouteId == profile.id) {
                                Icon(
                                    imageVector = Icons.Rounded.Check,
                                    contentDescription = "Selected",
                                    tint = OnePalette.teal(isDark),
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                            IconButton(onClick = { onRemoveProfile(profile) }) {
                                Icon(
                                    imageVector = Icons.Rounded.Delete,
                                    contentDescription = "Delete profile",
                                    tint = OnePalette.tertiaryText(isDark),
                                    modifier = Modifier.size(20.dp),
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

        Spacer(modifier = Modifier.height(12.dp))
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

private fun countryCodeToFlag(countryCode: String): String {
    val cc = countryCode.trim().uppercase()
    if (cc.length != 2 || cc.any { it !in 'A'..'Z' }) return "\uD83C\uDF10"
    val first = Character.toChars(0x1F1E6 + (cc[0] - 'A'))
    val second = Character.toChars(0x1F1E6 + (cc[1] - 'A'))
    return String(first) + String(second)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ImportProfileModalSheet(
    isDark: Boolean,
    onDismiss: () -> Unit,
    onImported: (ImportedProfile) -> Unit,
) {
    val context = LocalContext.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var rawInput by remember { mutableStateOf("") }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var showingQrScanner by remember { mutableStateOf(false) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            try {
                val text = context.contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
                if (text != null) {
                    rawInput = text
                    errorMessage = null
                } else {
                    errorMessage = "Could not read selected file."
                }
            } catch (e: Exception) {
                errorMessage = "Could not read file: ${e.message ?: "unknown error"}"
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                text = "Import Profile",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = OnePalette.primaryText(isDark),
            )

            FilledTonalButton(
                onClick = { filePicker.launch(arrayOf("*/*")) },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(Icons.Rounded.UploadFile, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Choose .ovpn or WireGuard .conf File")
            }

            FilledTonalButton(
                onClick = { showingQrScanner = true },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(Icons.Rounded.QrCodeScanner, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(8.dp))
                Text("Scan WireGuard QR Code")
            }

            OutlinedTextField(
                value = rawInput,
                onValueChange = {
                    rawInput = it
                    errorMessage = null
                },
                label = { Text("Paste Configuration") },
                placeholder = { Text("vless://, hysteria2://, hy2://, WireGuard INI, or .ovpn") },
                textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                minLines = 5,
                maxLines = 8,
                modifier = Modifier.fillMaxWidth(),
            )

            Text(
                text = "Supports OpenVPN (.ovpn), WireGuard (.conf / INI), vless://, hysteria2://, and hy2:// profiles from your provider or personal server.",
                style = MaterialTheme.typography.bodySmall,
                color = OnePalette.secondaryText(isDark),
            )

            if (errorMessage != null) {
                Text(
                    text = errorMessage.orEmpty(),
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.DangerRed,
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
                Spacer(modifier = Modifier.width(8.dp))
                Button(
                    onClick = {
                        try {
                            val parsed = ProtocolParser.parse(rawInput)
                            onImported(parsed)
                        } catch (e: Exception) {
                            errorMessage = e.message ?: "Unable to parse profile."
                        }
                    },
                ) {
                    Text("Add")
                }
            }
        }
    }
}
