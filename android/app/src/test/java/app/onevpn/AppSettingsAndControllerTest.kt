package app.onevpn

import app.onevpn.data.AppSettings
import app.onevpn.data.FirebaseAnonymousAuthException
import app.onevpn.data.FirebaseAnonymousAuthService
import app.onevpn.data.FirebaseHttpClient
import app.onevpn.data.InMemoryKeyValueStore
import app.onevpn.data.InMemoryProfileSecretStore
import app.onevpn.data.ProtocolParser
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.ImportedProfile
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import app.onevpn.vpn.VpnSessionController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class AppSettingsAndControllerTest {

    private fun loadBundledCatalog(): ServerCatalog {
        val moduleRelative = File("src/main/assets/${ServerCatalog.ASSET_BOOTSTRAP_CATALOG}")
        val file = if (moduleRelative.exists()) moduleRelative else File("app/src/main/assets/${ServerCatalog.ASSET_BOOTSTRAP_CATALOG}")
        return ServerCatalog.fromJson(file.readText())
    }

    @Test
    fun defaultsMatchZeroServerLightThemePlan() {
        val settings = AppSettings(InMemoryKeyValueStore())
        val snap = settings.current

        assertEquals(AppTheme.LIGHT, snap.theme)
        assertEquals(TunnelMode.FULL_TUNNEL, snap.tunnelMode)
        assertEquals(RoutingProfile.FULL_SPEED, snap.routingProfile)
        assertEquals(DNSProvider.CLOUDFLARE_MALWARE, snap.dnsProvider)
        assertFalse(snap.regionalDirectBypass)
        assertTrue(snap.lanBypass)
        assertTrue(snap.killSwitch)
        assertTrue(snap.postQuantum)
        assertFalse(snap.trafficPadding)
        assertFalse(snap.effectiveTrafficPadding)
        assertFalse(snap.multiHop)
        assertFalse(snap.effectiveMultiHop)
        assertFalse(snap.blockAds)
        assertFalse(snap.blockTrackers)
        assertEquals(SplitTunnelMode.EXCLUDE, snap.splitMode)
        assertTrue(snap.selectedAppPackages.isEmpty())
        assertTrue(snap.customRules.isEmpty())
        assertEquals(4, snap.anonymousId.split(' ').size)
        assertTrue(snap.anonymousId.split(' ').all { it.length == 4 && it.all(Char::isDigit) })
    }

    @Test
    fun settingsPersistAcrossReload() {
        val store = InMemoryKeyValueStore()
        val secrets = InMemoryProfileSecretStore()
        val settings = AppSettings(store, secrets)
        val initialId = settings.current.anonymousId
        settings.setTheme(AppTheme.DARK)
        settings.setRoutingProfile(RoutingProfile.FULL_MASK)
        settings.setDnsProvider(DNSProvider.QUAD9)
        settings.setSplitMode(SplitTunnelMode.INCLUDE)
        settings.toggleAppPackage("com.example.chat")
        settings.setSplitMode(SplitTunnelMode.EXCLUDE)
        assertFalse(settings.isAppPackageSelected("com.example.chat"))
        settings.toggleAppPackage("com.example.bank")
        settings.setSplitMode(SplitTunnelMode.INCLUDE)
        assertTrue(settings.isAppPackageSelected("com.example.chat"))
        assertFalse(settings.isAppPackageSelected("com.example.bank"))
        assertTrue(RoutingRules.isValidRule("example.com"))
        assertTrue(RoutingRules.isValidRule("10.0.0.0/8"))
        assertFalse(RoutingRules.isValidRule("not a rule"))
        settings.addCustomRule("WWW.Example.CN.")
        settings.setBlockAds(true)
        settings.setBlockTrackers(true)
        val profile = ProtocolParser.parse("hy2://secret@hy.example:8443#Fast-Hy2")
        settings.addProfile(profile)
        settings.regenerateAnonymousId()

        val rawStoredProfiles = store.getString("customProfiles", null) ?: ""
        assertFalse(rawStoredProfiles.contains("secret"))

        val reloaded = AppSettings(store, secrets)
        val snap = reloaded.current
        assertEquals(AppTheme.DARK, snap.theme)
        assertEquals(RoutingProfile.FULL_MASK, snap.routingProfile)
        assertEquals(DNSProvider.QUAD9, snap.dnsProvider)
        assertEquals(SplitTunnelMode.INCLUDE, snap.splitMode)
        assertTrue(reloaded.isAppPackageSelected("com.example.chat"))
        assertTrue("example.cn" in snap.customRules)
        assertTrue(snap.blockAds)
        assertTrue(snap.blockTrackers)
        assertEquals(1, snap.customProfiles.size)
        assertEquals("", snap.customProfiles.first().rawConfig)
        assertEquals(profile.rawConfig, reloaded.rawConfigFor(profile.id))
        assertEquals(profile.id, snap.selectedRouteId)
        assertNotEquals(initialId, snap.anonymousId)

        reloaded.removeProfile(profile)
        assertNull(reloaded.rawConfigFor(profile.id))
    }

    @Test
    fun nextDnsAndMullvadProvidersConfigured() {
        assertEquals("https://dns.nextdns.io", DNSProvider.NEXTDNS.endpoint)
        assertEquals(listOf("45.90.28.0", "45.90.30.0"), DNSProvider.NEXTDNS.dnsIpv4Servers)
        assertEquals("https://dns.mullvad.net/dns-query", DNSProvider.MULLVAD.endpoint)
        assertEquals(listOf("194.242.2.2", "194.242.2.3"), DNSProvider.MULLVAD.dnsIpv4Servers)
    }

    @Test
    fun legacyPlaintextProfilesMigrateToSecretStore() {
        val store = InMemoryKeyValueStore()
        val legacyJson = """[{"id":"legacy-1","name":"Legacy","host":"hy.example","port":8443,"vpnProtocol":"hysteria2","isFullMaskCapable":true,"rawConfig":"hy2://legacy-private@hy.example:8443#Legacy"}]"""
        store.putString("customProfiles", legacyJson)

        val secrets = InMemoryProfileSecretStore()
        val settings = AppSettings(store, secrets)

        val rewritten = store.getString("customProfiles", null) ?: ""
        assertFalse(rewritten.contains("legacy-private"))
        assertEquals("", settings.current.customProfiles.first().rawConfig)
        assertEquals("hy2://legacy-private@hy.example:8443#Legacy", settings.rawConfigFor("legacy-1"))
    }

    @Test
    fun firebaseAnonymousAuthStoresSecretsAndSignsOut() {
        val mockClient = object : FirebaseHttpClient {
            override fun postJson(url: String, body: String): Pair<Int, String> {
                assertTrue(url.startsWith("https://identitytoolkit.googleapis.com/v1/accounts:signUp"))
                return 200 to """{"localId":"android-anon-1","refreshToken":"android-refresh-2"}"""
            }
        }
        val secrets = InMemoryProfileSecretStore()
        val unconfigured = FirebaseAnonymousAuthService(secrets, mockClient) { null }
        assertFalse(unconfigured.isConfigured)
        val threwNotConfigured = try {
            unconfigured.signInAnonymously()
            false
        } catch (_: FirebaseAnonymousAuthException.NotConfigured) {
            true
        }
        assertTrue(threwNotConfigured)

        val service = FirebaseAnonymousAuthService(secrets, mockClient) { "test-api-key" }
        val session = service.signInAnonymously()
        assertEquals("android-anon-1", session.uid)
        assertEquals("android-refresh-2", session.refreshToken)
        assertEquals(session, service.currentSession)

        service.signOut()
        assertNull(service.currentSession)
    }

    @Test
    fun masterStopControlsEffectiveTrafficPaddingAndMultiHop() {
        val settings = AppSettings(InMemoryKeyValueStore())
        val catalog = loadBundledCatalog()
        val startedStops = mutableListOf<MasterStop>()
        var stopCalls = 0
        val controller = VpnSessionController(
            settings = settings,
            catalog = catalog,
            routingRules = RoutingRules(),
            onStartTunnel = { stop, _ -> startedStops.add(stop) },
            onStopTunnel = { stopCalls++ },
        )

        assertEquals(MasterStop.OFF, controller.currentStop)
        assertFalse(controller.effectiveTrafficPadding)
        assertFalse(controller.effectiveMultiHop)

        controller.selectMasterStop(MasterStop.DNS_ONLY)
        assertEquals(MasterStop.DNS_ONLY, controller.currentStop)
        assertEquals(TunnelMode.DNS_ONLY, settings.current.tunnelMode)
        assertFalse(controller.effectiveTrafficPadding)

        settings.setMultiHop(true)
        assertFalse(controller.effectiveMultiHop)

        controller.selectMasterStop(MasterStop.FULL_MASK)
        assertEquals(MasterStop.FULL_MASK, controller.currentStop)
        assertEquals(RoutingProfile.FULL_MASK, settings.current.routingProfile)
        // Traffic padding turns on automatically in Full Mask even when manual toggle is false.
        assertFalse(settings.current.trafficPadding)
        assertTrue(controller.effectiveTrafficPadding)
        // Multi-Hop is active only in Full Mask.
        assertTrue(controller.effectiveMultiHop)
        assertTrue(controller.activeRouteTitle.startsWith("Multi-Hop · "))

        controller.selectMasterStop(MasterStop.FULL_SPEED)
        assertEquals(MasterStop.FULL_SPEED, controller.currentStop)
        assertEquals(RoutingProfile.FULL_SPEED, settings.current.routingProfile)
        assertFalse(controller.effectiveTrafficPadding)
        assertFalse(controller.effectiveMultiHop)
        assertFalse(controller.activeRouteTitle.startsWith("Multi-Hop · "))

        // Manual traffic padding still applies in Full Speed if explicitly enabled.
        settings.setTrafficPadding(true)
        assertTrue(controller.effectiveTrafficPadding)

        controller.selectMasterStop(MasterStop.OFF)
        assertEquals(MasterStop.OFF, controller.currentStop)
        assertEquals(1, stopCalls)
        assertEquals(
            listOf(MasterStop.DNS_ONLY, MasterStop.FULL_MASK, MasterStop.FULL_SPEED),
            startedStops,
        )
    }

    @Test
    fun cloudflareTermsAreNeededOnlyForCloudflareUntilAccepted() {
        val store = InMemoryKeyValueStore()
        val settings = AppSettings(store)
        val controller = VpnSessionController(settings, loadBundledCatalog(), RoutingRules())

        assertTrue(controller.needsCloudflareTerms(MasterStop.FULL_SPEED))
        assertFalse(controller.needsCloudflareTerms(MasterStop.OFF))
        assertFalse(controller.needsCloudflareTerms(MasterStop.DNS_ONLY))
        // Private mode uses Tor unless the Cloudflare route is chosen.
        assertFalse(controller.needsCloudflareTerms(MasterStop.FULL_MASK))
        settings.setSelectedRouteId("cf-warp-masque")
        assertTrue(controller.needsCloudflareTerms(MasterStop.FULL_MASK))

        settings.addProfile(
            ImportedProfile("wg-1", "Home", "wg.example", 51820, VPNProtocol.WIREGUARD, false, "made-up"),
        )
        assertFalse(controller.needsCloudflareTerms(MasterStop.FULL_SPEED))

        settings.setSelectedRouteId("cf-warp-masque")
        settings.acceptCloudflareTerms()
        assertFalse(controller.needsCloudflareTerms(MasterStop.FULL_SPEED))
        assertTrue(AppSettings(store).current.hasAcceptedCloudflareTerms)

        store.putString("acceptedCloudflareTerms", "2000-01-01")
        assertFalse("Newer terms need a new answer", AppSettings(store).current.hasAcceptedCloudflareTerms)
    }

    @Test
    fun fullMaskAndTorRoutesSelectArtiTorEngine() {
        val settings = AppSettings(InMemoryKeyValueStore())
        val catalog = loadBundledCatalog()
        val controller = VpnSessionController(
            settings = settings,
            catalog = catalog,
            routingRules = RoutingRules(),
        )

        // Automatic + Full Speed uses WARP MASQUE (not Tor).
        settings.setSelectedRouteId("auto-stealth-cn")
        settings.setRoutingProfile(RoutingProfile.FULL_SPEED)
        val speedTarget = controller.resolveTarget()
        assertFalse(speedTarget.useTor)
        assertEquals("", speedTarget.exitCountry)

        // Automatic + Full Mask uses Arti Tor multi-hop to mask country/region IP.
        settings.setRoutingProfile(RoutingProfile.FULL_MASK)
        val maskTarget = controller.resolveTarget()
        assertTrue(maskTarget.useTor)
        assertEquals("", maskTarget.exitCountry)

        // Explicit Cloudflare WARP stays on WARP even in Full Mask.
        settings.setSelectedRouteId("cf-warp-masque")
        assertFalse(controller.resolveTarget().useTor)

        // Tor Bridge / Hybrid routes always use Arti Tor.
        settings.setRoutingProfile(RoutingProfile.FULL_SPEED)
        settings.setSelectedRouteId("tor-webtunnel-cn")
        assertTrue(controller.resolveTarget().useTor)
        settings.setSelectedRouteId("hybrid-warp-tor")
        assertTrue(controller.resolveTarget().useTor)

        // Free Exit Country pins exitCountry and uses Arti Tor.
        settings.setSelectedRouteId("tor-exit-de")
        val deTarget = controller.resolveTarget()
        assertTrue(deTarget.useTor)
        assertEquals("DE", deTarget.exitCountry)
    }
}
