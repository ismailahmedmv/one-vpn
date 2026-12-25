package app.onevpn

import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog
import app.onevpn.model.DNSProvider
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import app.onevpn.vpn.LocalFallbackTunnelAdapter
import app.onevpn.vpn.TunnelCoreConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ServerCatalogTest {

    private fun catalogFile(): File {
        val moduleRelative = File("src/main/assets/${ServerCatalog.ASSET_BOOTSTRAP_CATALOG}")
        if (moduleRelative.exists()) return moduleRelative
        return File("app/src/main/assets/${ServerCatalog.ASSET_BOOTSTRAP_CATALOG}")
    }

    @Test
    fun parsesBundledZeroServerCatalogAndFailoverSequences() {
        val rawJson = catalogFile().readText()
        val parsed = ServerCatalog.parseCatalog(rawJson)
        assertEquals(1, parsed.schemaVersion)
        assertTrue(parsed.zeroServerCost)
        assertEquals(17, parsed.servers.size)

        val catalog = ServerCatalog.fromJson(rawJson)
        val hybrid = catalog.route("hybrid-warp-tor")
        assertNotNull(hybrid)
        assertEquals("Cloudflare + Tor Hybrid", hybrid?.name)
        assertTrue(hybrid?.freeTier == true)

        assertNotNull(catalog.route("auto-stealth-cn"))
        assertNotNull(catalog.route("cf-warp-masque"))
        assertNotNull(catalog.route("tor-webtunnel-cn"))
        assertNotNull(catalog.route("tor-snowflake-cn"))
        assertEquals("DE", catalog.route("tor-exit-de")?.exitCountry)
        assertEquals("US", catalog.route("tor-exit-us")?.exitCountry)

        val fullMaskOrder = VPNProtocol.failoverOrder(RoutingProfile.FULL_MASK)
        assertEquals(
            listOf(VPNProtocol.MASQUE, VPNProtocol.TOR_WEBTUNNEL, VPNProtocol.TOR_SNOWFLAKE),
            fullMaskOrder.take(3),
        )
        val fullSpeedOrder = VPNProtocol.failoverOrder(RoutingProfile.FULL_SPEED)
        assertEquals(
            listOf(VPNProtocol.MASQUE, VPNProtocol.WIREGUARD),
            fullSpeedOrder.take(2),
        )

        val warpNode = catalog.route("cf-warp-masque")
        assertEquals(
            listOf(VPNProtocol.MASQUE, VPNProtocol.WIREGUARD),
            catalog.failoverSequence(warpNode, RoutingProfile.FULL_SPEED, VPNProtocol.AUTOMATIC),
        )
        assertEquals(
            listOf(VPNProtocol.HYSTERIA2),
            catalog.failoverSequence(warpNode, RoutingProfile.FULL_SPEED, VPNProtocol.HYSTERIA2),
        )
    }

    @Test
    fun localFallbackTunnelAdapterTracksLifecycle() {
        val adapter = LocalFallbackTunnelAdapter()
        assertFalse(adapter.isRunning())
        val config = TunnelCoreConfig(
            tunnelMode = TunnelMode.FULL_TUNNEL,
            routingProfile = RoutingProfile.FULL_MASK,
            protocol = VPNProtocol.TOR_WEBTUNNEL,
            endpointHost = "bridges.torproject.org",
            endpointPort = 443,
            dnsProvider = DNSProvider.CLOUDFLARE_MALWARE,
            killSwitch = true,
            postQuantum = true,
            effectiveTrafficPadding = true,
            effectiveMultiHop = false,
            tlsFragmentation = true,
            blockAds = false,
            blockTrackers = false,
            regionalDirectBypass = true,
            lanBypass = true,
            rawCustomConfig = null,
            tunFd = 42,
        )
        assertTrue(adapter.start(config, RoutingRules()).isSuccess)
        assertTrue(adapter.isRunning())
        assertEquals(42, adapter.lastConfig?.tunFd)

        adapter.stop()
        assertFalse(adapter.isRunning())
    }
}
