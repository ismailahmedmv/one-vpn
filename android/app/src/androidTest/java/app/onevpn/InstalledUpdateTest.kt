package app.onevpn

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.onevpn.data.AppSettings
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.RoutingProfile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Checks the data left by an older installed version, through the real
 * SharedPreferences and Android Keystore. tools/e2e_android_update.sh saves that
 * data, installs this version on top, and then runs this test.
 */
@RunWith(AndroidJUnit4::class)
class InstalledUpdateTest {
    @Test
    fun updateKeepsProfilesRulesAndSettings() {
        val fromUpdateScript = InstrumentationRegistry.getArguments().getString("afterUpdate") == "true"
        assumeTrue("Runs only from tools/e2e_android_update.sh", fromUpdateScript)

        val settings = AppSettings.fromContext(InstrumentationRegistry.getInstrumentation().targetContext)
        val snap = settings.current
        assertEquals(AppTheme.DARK, snap.theme)
        assertEquals(RoutingProfile.FULL_MASK, snap.routingProfile)
        assertEquals(DNSProvider.QUAD9, snap.dnsProvider)
        assertFalse(snap.killSwitch)
        assertFalse(snap.lanBypass)
        assertTrue(snap.blockAds)
        assertEquals("1111 2222 3333 4444", snap.anonymousId)
        assertEquals(listOf("example.org", "10.1.0.0/16"), snap.customRules)
        assertEquals(setOf("com.example.bank", "com.example.tv"), snap.excludedAppPackages)
        assertEquals("update-test", snap.selectedRouteId)
        assertEquals(listOf("Update test profile"), snap.customProfiles.map { it.name })
        assertEquals("hy2://made-up@hy.example:8443#Update", settings.rawConfigFor("update-test"))
    }
}
