package app.onevpn.data

import android.content.res.AssetManager
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import java.io.InputStream
import java.util.Locale

data class Ipv4Cidr(
    val address: String,
    val prefixLength: Int,
)

/**
 * Loads bundled routing lists (`regional-direct-domains.txt`, `ad-domains.txt`,
 * `tracker-domains.txt`) and evaluates domain/IP split-tunneling and optional
 * DNS filtering decisions cleanly on both Android and pure JVM unit tests.
 */
class RoutingRules(
    regionalDirectDomains: Set<String> = emptySet(),
    adDomains: Set<String> = emptySet(),
    trackerDomains: Set<String> = emptySet(),
) {
    val regionalDirectDomains: Set<String> = regionalDirectDomains.mapTo(HashSet()) { normalize(it) }
    val adDomains: Set<String> = adDomains.mapTo(HashSet()) { normalize(it) }
    val trackerDomains: Set<String> = trackerDomains.mapTo(HashSet()) { normalize(it) }

    fun shouldBlockDomain(
        host: String,
        blockAds: Boolean,
        blockTrackers: Boolean,
    ): Boolean {
        val normalized = normalize(host)
        if (normalized.isEmpty()) return false
        if (blockAds && matchesAnySuffix(normalized, adDomains)) return true
        if (blockTrackers && matchesAnySuffix(normalized, trackerDomains)) return true
        return false
    }

    fun shouldBypass(
        host: String,
        profile: RoutingProfile,
        regionalDirectEnabled: Boolean = true,
        customRules: List<String> = emptyList(),
        splitMode: SplitTunnelMode = SplitTunnelMode.EXCLUDE,
    ): Boolean {
        val normalized = normalize(host)
        if (normalized.isEmpty()) return false

        val matchedCustom = customRules.any { rule ->
            val cleanRule = normalize(rule)
            cleanRule.isNotEmpty() && matches(normalized, cleanRule)
        }
        val matchedRegional = profile.isFullMask &&
            regionalDirectEnabled &&
            matchesAnySuffix(normalized, regionalDirectDomains)

        return when (splitMode) {
            SplitTunnelMode.EXCLUDE -> matchedCustom || matchedRegional
            SplitTunnelMode.INCLUDE -> !matchedCustom
        }
    }

    fun matches(host: String, suffix: String): Boolean {
        if (suffix.isEmpty()) return false
        return host == suffix || host.endsWith(".$suffix")
    }

    private fun matchesAnySuffix(normalizedHost: String, domainSet: Set<String>): Boolean {
        if (domainSet.isEmpty()) return false
        if (normalizedHost in domainSet) return true
        var dot = normalizedHost.indexOf('.')
        while (dot >= 0 && dot + 1 < normalizedHost.length) {
            val candidate = normalizedHost.substring(dot + 1)
            if (candidate in domainSet) return true
            dot = normalizedHost.indexOf('.', dot + 1)
        }
        return false
    }

    companion object {
        const val ASSET_REGIONAL_DIRECT = "regional-direct-domains.txt"
        const val ASSET_AD_DOMAINS = "ad-domains.txt"
        const val ASSET_TRACKER_DOMAINS = "tracker-domains.txt"

        val LAN_EXCLUDED_CIDRS: List<Ipv4Cidr> = listOf(
            Ipv4Cidr("10.0.0.0", 8),
            Ipv4Cidr("100.64.0.0", 10),
            Ipv4Cidr("127.0.0.0", 8),
            Ipv4Cidr("169.254.0.0", 16),
            Ipv4Cidr("172.16.0.0", 12),
            Ipv4Cidr("192.168.0.0", 16),
        )

        fun fromAssets(assets: AssetManager): RoutingRules {
            val regional = openAssetList(assets, ASSET_REGIONAL_DIRECT)
            val ads = openAssetList(assets, ASSET_AD_DOMAINS)
            val trackers = openAssetList(assets, ASSET_TRACKER_DOMAINS)
            return RoutingRules(regional, ads, trackers)
        }

        fun fromStreams(
            regionalDirect: InputStream?,
            adDomains: InputStream?,
            trackerDomains: InputStream?,
        ): RoutingRules = RoutingRules(
            regionalDirectDomains = parseDomainStream(regionalDirect),
            adDomains = parseDomainStream(adDomains),
            trackerDomains = parseDomainStream(trackerDomains),
        )

        fun parseDomainText(text: String): Set<String> =
            text.lineSequence()
                .map { it.trim().lowercase(Locale.ROOT) }
                .filter { it.isNotEmpty() && !it.startsWith("#") }
                .mapTo(HashSet()) { normalize(it) }

        fun normalize(host: String): String {
            var clean = host.trim().lowercase(Locale.ROOT)
            if (clean.endsWith(".")) {
                clean = clean.dropLast(1)
            }
            if (clean.startsWith("www.")) {
                clean = clean.removePrefix("www.")
            }
            return clean
        }

        /**
         * Validates a domain name, IPv4/IPv6 literal, or IPv4/IPv6 CIDR string.
         */
        fun isValidRule(raw: String): Boolean {
            val cleaned = normalize(raw)
            if (cleaned.isEmpty()) return false
            if (parseIpv4Cidr(cleaned) != null || parseIpv6Cidr(cleaned) != null) return true
            if (isIpv4Literal(cleaned) || isIpv6Literal(cleaned)) return true
            if (!cleaned.contains('.') || cleaned.contains(' ') || cleaned.contains('/')) return false
            val labels = cleaned.split('.')
            return labels.all { label ->
                label.isNotEmpty() &&
                    label.length <= 63 &&
                    !label.startsWith('-') &&
                    !label.endsWith('-') &&
                    label.all { it.isLetterOrDigit() || it == '-' }
            }
        }

        fun parseIpv4Cidr(raw: String): Ipv4Cidr? {
            val cleaned = normalize(raw)
            val parts = cleaned.split('/')
            if (parts.size != 2) return null
            val prefix = parts[1].toIntOrNull() ?: return null
            if (prefix !in 0..32) return null
            return if (isIpv4Literal(parts[0])) Ipv4Cidr(parts[0], prefix) else null
        }

        fun parseIpv6Cidr(raw: String): Pair<String, Int>? {
            val cleaned = normalize(raw)
            val parts = cleaned.split('/')
            if (parts.size != 2) return null
            val prefix = parts[1].toIntOrNull() ?: return null
            if (prefix !in 0..128) return null
            return if (isIpv6Literal(parts[0])) parts[0] to prefix else null
        }

        private fun isIpv4Literal(ip: String): Boolean {
            val parts = ip.split('.')
            if (parts.size != 4) return false
            return parts.all { p -> p.toIntOrNull()?.let { it in 0..255 } == true }
        }

        private fun isIpv6Literal(ip: String): Boolean =
            ip.contains(':') &&
                !ip.contains(' ') &&
                runCatching { java.net.InetAddress.getByName(ip) is java.net.Inet6Address }.getOrDefault(false)

        /**
         * Detects RFC1918, CGNAT, loopback, and link-local IPv4 addresses.
         */
        fun isPrivateIPv4(address: String): Boolean {
            val parts = address.split('.')
            if (parts.size != 4) return false
            val octets = IntArray(4)
            for (i in 0..3) {
                val value = parts[i].toIntOrNull() ?: return false
                if (value !in 0..255) return false
                octets[i] = value
            }
            val a = octets[0]
            val b = octets[1]
            if (a == 10 || a == 127) return true
            if (a == 192 && b == 168) return true
            if (a == 172 && b in 16..31) return true
            if (a == 100 && b in 64..127) return true
            if (a == 169 && b == 254) return true
            return false
        }

        /**
         * Computes disjoint IPv4 CIDR routes covering `0.0.0.0/0` minus all
         * private/LAN ranges so LAN bypass works consistently on API 26–32
         * (before `VpnService.Builder.excludeRoute` was introduced in API 33).
         */
        fun computePublicIpv4RoutesExcludingLan(): List<Ipv4Cidr> {
            var ranges = listOf(0L to 0xFFFFFFFFL)
            for (cidr in LAN_EXCLUDED_CIDRS) {
                val (exStart, exEnd) = cidrToRange(cidr)
                val next = mutableListOf<Pair<Long, Long>>()
                for ((lo, hi) in ranges) {
                    if (exEnd < lo || exStart > hi) {
                        next.add(lo to hi)
                    } else {
                        if (exStart > lo) next.add(lo to (exStart - 1L))
                        if (exEnd < hi) next.add((exEnd + 1L) to hi)
                    }
                }
                ranges = next
            }
            val result = mutableListOf<Ipv4Cidr>()
            for ((lo, hi) in ranges) {
                var cur = lo
                while (cur <= hi) {
                    val remaining = hi - cur + 1L
                    val maxAlign = if (cur == 0L) 1L shl 32 else java.lang.Long.lowestOneBit(cur)
                    val maxSize = java.lang.Long.highestOneBit(remaining)
                    val blockSize = minOf(maxAlign, maxSize)
                    val prefix = 32 - java.lang.Long.numberOfTrailingZeros(blockSize)
                    result.add(Ipv4Cidr(longToIpv4(cur), prefix))
                    cur += blockSize
                }
            }
            return result
        }

        private fun cidrToRange(cidr: Ipv4Cidr): Pair<Long, Long> {
            val ip = ipv4ToLong(cidr.address)
            val hostBits = 32 - cidr.prefixLength
            val mask = if (hostBits == 32) 0L else (0xFFFFFFFFL shl hostBits) and 0xFFFFFFFFL
            val start = ip and mask
            val end = start or ((1L shl hostBits) - 1L)
            return start to end
        }

        private fun ipv4ToLong(ip: String): Long {
            val p = ip.split('.')
            return ((p[0].toLong() shl 24) or
                (p[1].toLong() shl 16) or
                (p[2].toLong() shl 8) or
                p[3].toLong()) and 0xFFFFFFFFL
        }

        private fun longToIpv4(value: Long): String =
            "${(value ushr 24) and 0xFF}.${(value ushr 16) and 0xFF}.${(value ushr 8) and 0xFF}.${value and 0xFF}"

        private fun openAssetList(assets: AssetManager, name: String): Set<String> =
            try {
                assets.open(name).use { parseDomainStream(it) }
            } catch (_: Exception) {
                emptySet()
            }

        private fun parseDomainStream(stream: InputStream?): Set<String> {
            if (stream == null) return emptySet()
            return parseDomainText(stream.bufferedReader().use { it.readText() })
        }
    }
}
