package app.onevpn

import app.onevpn.data.AppSettings
import app.onevpn.data.InMemoryKeyValueStore
import app.onevpn.data.InMemoryProfileSecretStore
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.ImportedProfile
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Loads data exactly as released versions saved it and checks that this version
 * keeps all of it. Keys and values are written out by hand on purpose: when a
 * test here fails, migrate the old data in AppSettings, never edit the fixture.
 * After a release that changes what is saved, add a fixture for that version.
 */
class UpdateKeepsDataTest {
    private val secrets = InMemoryProfileSecretStore().apply {
        putSecret("wg-1", "[Interface]\nPrivateKey = made-up")
        putSecret("hy-2", "hy2://made-up@hy.example:8443#Work")
    }

    /** Everything that 1.0.0 to 1.2.0 store alike, each set to a non-default value. */
    private fun commonStore() = InMemoryKeyValueStore().apply {
        putString("appTheme", "dark")
        putString("tunnelMode", "dns-only")
        putString("routingProfile", "full-mask")
        putString("preferredProtocol", "wireguard")
        putString("dnsProvider", "quad9-doh")
        putString("selectedRouteId", "wg-1")
        putBoolean("multiHop", true)
        putBoolean("regionalDirectBypass", true)
        putBoolean("lanBypass", false)
        putBoolean("trustedWifiPause", true)
        putString("customRules", """["example.org","10.1.0.0/16"]""")
        putBoolean("tlsFragmentation", false)
        putBoolean("autoHotSwap", false)
        putBoolean("killSwitch", false)
        putBoolean("postQuantum", false)
        putBoolean("trafficPadding", true)
        putBoolean("blockAds", true)
        putBoolean("blockTrackers", true)
        putBoolean("biometricLock", true)
        putString("anonymousID", "1111 2222 3333 4444")
        putString(
            "customProfiles",
            """[{"id":"wg-1","name":"Home","host":"wg.example","port":51820,"vpnProtocol":"wireguard","isFullMaskCapable":false,"rawConfig":""},""" +
                """{"id":"hy-2","name":"Work","host":"hy.example","port":8443,"vpnProtocol":"hysteria2","isFullMaskCapable":true,"rawConfig":""}]""",
        )
    }

    private fun expected(
        splitMode: SplitTunnelMode,
        excluded: Set<String>,
        included: Set<String>,
        hasSeenTrustCard: Boolean,
    ) = SettingsSnapshot(
        theme = AppTheme.DARK,
        tunnelMode = TunnelMode.DNS_ONLY,
        routingProfile = RoutingProfile.FULL_MASK,
        preferredProtocol = VPNProtocol.WIREGUARD,
        dnsProvider = DNSProvider.QUAD9,
        selectedRouteId = "wg-1",
        multiHop = true,
        splitMode = splitMode,
        regionalDirectBypass = true,
        lanBypass = false,
        trustedWifiPause = true,
        excludedAppPackages = excluded,
        includedAppPackages = included,
        customRules = listOf("example.org", "10.1.0.0/16"),
        tlsFragmentation = false,
        autoHotSwap = false,
        killSwitch = false,
        postQuantum = false,
        trafficPadding = true,
        blockAds = true,
        blockTrackers = true,
        biometricLock = true,
        hasSeenTrustCard = hasSeenTrustCard,
        anonymousId = "1111 2222 3333 4444",
        customProfiles = listOf(
            ImportedProfile("wg-1", "Home", "wg.example", 51820, VPNProtocol.WIREGUARD, false, ""),
            ImportedProfile("hy-2", "Work", "hy.example", 8443, VPNProtocol.HYSTERIA2, true, ""),
        ),
    )

    private fun assertKept(store: InMemoryKeyValueStore, expected: SettingsSnapshot) {
        // The second pass is the next launch after the update.
        repeat(2) {
            val settings = AppSettings(store, secrets)
            assertEquals(expected, settings.current)
            assertEquals("[Interface]\nPrivateKey = made-up", settings.rawConfigFor("wg-1"))
            assertEquals("hy2://made-up@hy.example:8443#Work", settings.rawConfigFor("hy-2"))
        }
    }

    @Test
    fun updateFrom120KeepsEverything() {
        val store = commonStore().apply {
            putString("splitMode", "include")
            putStringSet("excludedAppPackages", setOf("com.example.bank"))
            putStringSet("includedAppPackages", setOf("com.example.chat", "com.example.mail"))
            putBoolean("hasSeenTrustCard", true)
        }
        assertKept(
            store,
            expected(
                SplitTunnelMode.INCLUDE,
                excluded = setOf("com.example.bank"),
                included = setOf("com.example.chat", "com.example.mail"),
                hasSeenTrustCard = true,
            ),
        )
    }

    @Test
    fun updateFrom109KeepsAppsThatSkipTheVpn() {
        val store = commonStore().apply {
            putString("splitMode", "exclude")
            putStringSet("selectedAppPackages", setOf("com.example.bank", "com.example.tv"))
        }
        assertKept(
            store,
            expected(
                SplitTunnelMode.EXCLUDE,
                excluded = setOf("com.example.bank", "com.example.tv"),
                included = emptySet(),
                hasSeenTrustCard = false,
            ),
        )
    }

    @Test
    fun updateFrom109KeepsOnlyProtectedApps() {
        val store = commonStore().apply {
            putString("splitMode", "include")
            putStringSet("selectedAppPackages", setOf("com.example.chat"))
        }
        assertKept(
            store,
            expected(
                SplitTunnelMode.INCLUDE,
                excluded = emptySet(),
                included = setOf("com.example.chat"),
                hasSeenTrustCard = false,
            ),
        )
    }

    @Test
    fun oldAppListNeverReplacesOrReturnsAfterNewerChoices() {
        val store = InMemoryKeyValueStore().apply {
            putStringSet("selectedAppPackages", setOf("com.example.old"))
            putStringSet("includedAppPackages", setOf("com.example.new"))
        }
        assertEquals(emptySet<String>(), AppSettings(store).current.excludedAppPackages)

        val cleared = InMemoryKeyValueStore().apply {
            putStringSet("selectedAppPackages", setOf("com.example.old"))
        }
        AppSettings(cleared).toggleAppPackage("com.example.old")
        assertEquals(emptySet<String>(), AppSettings(cleared).current.excludedAppPackages)
    }
}
