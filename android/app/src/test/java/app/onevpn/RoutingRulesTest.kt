package app.onevpn

import app.onevpn.data.Ipv4Cidr
import app.onevpn.data.RoutingRules
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class RoutingRulesTest {

    private fun assetFile(name: String): File {
        val moduleRelative = File("src/main/assets/$name")
        if (moduleRelative.exists()) return moduleRelative
        return File("app/src/main/assets/$name")
    }

    private fun loadBundledRules(): RoutingRules = RoutingRules.fromStreams(
        regionalDirect = assetFile(RoutingRules.ASSET_REGIONAL_DIRECT).inputStream(),
        adDomains = assetFile(RoutingRules.ASSET_AD_DOMAINS).inputStream(),
        trackerDomains = assetFile(RoutingRules.ASSET_TRACKER_DOMAINS).inputStream(),
    )

    @Test
    fun loadsBundledListsAndEvaluatesBlockingAndBypass() {
        val rules = loadBundledRules()
        assertTrue(rules.regionalDirectDomains.size >= 50)
        assertTrue(rules.adDomains.size >= 70)
        assertTrue(rules.trackerDomains.size >= 60)

        // Optional ad & tracker blocking (off by default)
        assertFalse(rules.shouldBlockDomain("ads.doubleclick.net", blockAds = false, blockTrackers = false))
        assertTrue(rules.shouldBlockDomain("ads.doubleclick.net", blockAds = true, blockTrackers = false))
        assertTrue(rules.shouldBlockDomain("www.google-analytics.com", blockAds = false, blockTrackers = true))
        assertFalse(rules.shouldBlockDomain("example.org", blockAds = true, blockTrackers = true))

        // Regional direct routing applies only in Full Mask when enabled
        assertTrue(rules.shouldBypass("pay.alipay.com", profile = RoutingProfile.FULL_MASK))
        assertTrue(rules.shouldBypass("sub.example.cn", profile = RoutingProfile.FULL_MASK))
        assertFalse(
            rules.shouldBypass(
                host = "pay.alipay.com",
                profile = RoutingProfile.FULL_MASK,
                regionalDirectEnabled = false,
            )
        )
        assertFalse(rules.shouldBypass("pay.alipay.com", profile = RoutingProfile.FULL_SPEED))
        assertFalse(rules.shouldBypass("google.com", profile = RoutingProfile.FULL_MASK))

        // Custom rules in exclude vs include mode
        assertTrue(
            rules.shouldBypass(
                host = "www.home-nas.local.",
                profile = RoutingProfile.FULL_SPEED,
                customRules = listOf("home-nas.local"),
                splitMode = SplitTunnelMode.EXCLUDE,
            )
        )
        assertFalse(
            rules.shouldBypass(
                host = "www.work.example.org",
                profile = RoutingProfile.FULL_MASK,
                customRules = listOf("work.example.org"),
                splitMode = SplitTunnelMode.INCLUDE,
            )
        )
        assertTrue(
            rules.shouldBypass(
                host = "other.example.org",
                profile = RoutingProfile.FULL_MASK,
                customRules = listOf("work.example.org"),
                splitMode = SplitTunnelMode.INCLUDE,
            )
        )
    }

    @Test
    fun detectsPrivateIpv4Addresses() {
        assertTrue(RoutingRules.isPrivateIPv4("192.168.1.1"))
        assertTrue(RoutingRules.isPrivateIPv4("10.0.0.5"))
        assertTrue(RoutingRules.isPrivateIPv4("172.16.0.1"))
        assertTrue(RoutingRules.isPrivateIPv4("172.31.255.254"))
        assertTrue(RoutingRules.isPrivateIPv4("100.64.0.1"))
        assertTrue(RoutingRules.isPrivateIPv4("127.0.0.1"))
        assertTrue(RoutingRules.isPrivateIPv4("169.254.10.20"))

        assertFalse(RoutingRules.isPrivateIPv4("1.1.1.1"))
        assertFalse(RoutingRules.isPrivateIPv4("8.8.8.8"))
        assertFalse(RoutingRules.isPrivateIPv4("172.32.0.1"))
        assertFalse(RoutingRules.isPrivateIPv4("100.63.255.255"))
        assertFalse(RoutingRules.isPrivateIPv4("999.1.1.1"))
        assertFalse(RoutingRules.isPrivateIPv4("not-an-ip"))
    }

    @Test
    fun publicRoutesExcludingLanCoverPublicIpsAndSkipPrivateIps() {
        val publicRoutes = RoutingRules.computePublicIpv4RoutesExcludingLan()
        assertTrue(publicRoutes.isNotEmpty())

        val privateSamples = listOf(
            "10.0.0.1",
            "100.64.0.1",
            "127.0.0.1",
            "169.254.1.1",
            "172.16.0.1",
            "192.168.1.1",
        )
        for (ip in privateSamples) {
            assertFalse("Expected $ip to be excluded", publicRoutes.any { cidrContains(it, ip) })
        }

        val publicSamples = listOf(
            "1.1.1.1",
            "8.8.8.8",
            "172.32.0.1",
            "192.169.0.1",
        )
        for (ip in publicSamples) {
            val matches = publicRoutes.count { cidrContains(it, ip) }
            assertEquals("Expected $ip in exactly one route", 1, matches)
        }
    }

    private fun cidrContains(cidr: Ipv4Cidr, ip: String): Boolean {
        val ipVal = toLong(ip)
        val baseVal = toLong(cidr.address)
        val hostBits = 32 - cidr.prefixLength
        val mask = if (hostBits == 32) 0L else (0xFFFFFFFFL shl hostBits) and 0xFFFFFFFFL
        return (ipVal and mask) == (baseVal and mask)
    }

    private fun toLong(ip: String): Long {
        val p = ip.split('.')
        return ((p[0].toLong() shl 24) or
            (p[1].toLong() shl 16) or
            (p[2].toLong() shl 8) or
            p[3].toLong()) and 0xFFFFFFFFL
    }
}
