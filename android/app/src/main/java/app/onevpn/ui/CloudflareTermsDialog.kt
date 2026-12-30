package app.onevpn.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import app.onevpn.data.CloudflareTerms

@Composable
fun CloudflareTermsDialog(onAccept: () -> Unit, onDecline: () -> Unit) {
    val uriHandler = LocalUriHandler.current
    // openUri throws when the device has no browser.
    fun openPage(url: String) {
        runCatching { uriHandler.openUri(url) }
    }
    AlertDialog(
        onDismissRequest = onDecline,
        title = { Text("Cloudflare's terms") },
        text = {
            NoLongScreenshots()
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text(
                    "This connection uses Cloudflare's network. When you agree, One VPN registers " +
                        "this device with Cloudflare, and Cloudflare's terms and privacy policy apply.\n\n" +
                        "You can use Safe DNS without agreeing.",
                )
                TextButton(onClick = { openPage(CloudflareTerms.TERMS_URL) }) { Text("Read the terms") }
                TextButton(onClick = { openPage(CloudflareTerms.PRIVACY_URL) }) { Text("Read the privacy policy") }
            }
        },
        confirmButton = { TextButton(onClick = onAccept) { Text("Agree and connect") } },
        dismissButton = { TextButton(onClick = onDecline) { Text("Not now") } },
    )
}
