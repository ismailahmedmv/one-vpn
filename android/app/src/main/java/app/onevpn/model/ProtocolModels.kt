package app.onevpn.model

enum class AppTheme(
    val rawValue: String,
    val displayName: String,
) {
    LIGHT("light", "Light"),
    DARK("dark", "Dark");

    companion object {
        fun fromRawValue(raw: String?): AppTheme =
            entries.firstOrNull { it.rawValue == raw } ?: LIGHT
    }
}

enum class TunnelMode(
    val rawValue: String,
    val shortName: String,
    val displayName: String,
) {
    FULL_TUNNEL("full-tunnel", "Full", "Full Tunnel"),
    DNS_ONLY("dns-only", "DNS", "DNS Only");

    companion object {
        fun fromRawValue(raw: String?): TunnelMode =
            entries.firstOrNull { it.rawValue == raw } ?: FULL_TUNNEL
    }
}

enum class RoutingProfile(
    val rawValue: String,
    val displayName: String,
    val subtitle: String,
) {
    FULL_SPEED(
        rawValue = "full-speed",
        displayName = "Full Speed",
        subtitle = "Maximum throughput · Direct routes",
    ),
    FULL_MASK(
        rawValue = "full-mask",
        displayName = "Full Mask",
        subtitle = "Maximum stealth · Obfuscated & regional bypass",
    );

    val isFullMask: Boolean
        get() = this == FULL_MASK

    companion object {
        fun fromRawValue(raw: String?): RoutingProfile =
            entries.firstOrNull { it.rawValue == raw } ?: FULL_SPEED
    }
}

enum class MasterStop(
    val index: Int,
    val shortLabel: String,
    val displayName: String,
) {
    OFF(0, "Off", "Off"),
    DNS_ONLY(1, "Safe DNS", "Safe DNS"),
    FULL_SPEED(2, "Fast", "Fast"),
    FULL_MASK(3, "Private", "Private");

    companion object {
        fun fromIndex(index: Int): MasterStop =
            entries.firstOrNull { it.index == index } ?: OFF
    }
}

enum class SplitTunnelMode(
    val rawValue: String,
    val displayName: String,
) {
    EXCLUDE("exclude", "Protect all apps except…"),
    INCLUDE("include", "Protect only these apps");

    companion object {
        fun fromRawValue(raw: String?): SplitTunnelMode =
            entries.firstOrNull { it.rawValue == raw } ?: EXCLUDE
    }
}

enum class VPNProtocol(
    val rawValue: String,
    val displayName: String,
    val isFullMaskCapable: Boolean,
) {
    AUTOMATIC("auto-stealth", "Automatic", true),
    MASQUE("masque", "Cloudflare MASQUE", false),
    TOR_WEBTUNNEL("tor-webtunnel", "Tor WebTunnel", true),
    TOR_SNOWFLAKE("tor-snowflake", "Tor Snowflake", true),
    VLESS_REALITY("vless-reality", "VLESS Reality", true),
    VLESS_XHTTP_CDN("vless-xhttp-cdn", "VLESS XHTTP CDN", true),
    HYSTERIA2("hysteria2", "Hysteria 2", true),
    WIREGUARD("wireguard", "WireGuard", false),
    OPENVPN("openvpn", "OpenVPN", false);

    companion object {
        fun fromRawValue(raw: String?): VPNProtocol? =
            entries.firstOrNull { it.rawValue == raw }

        fun fromRawValueOrDefault(raw: String?): VPNProtocol =
            fromRawValue(raw) ?: AUTOMATIC

        fun failoverOrder(profile: RoutingProfile): List<VPNProtocol> = when (profile) {
            RoutingProfile.FULL_MASK -> listOf(
                MASQUE,
                TOR_WEBTUNNEL,
                TOR_SNOWFLAKE,
                VLESS_REALITY,
                VLESS_XHTTP_CDN,
                HYSTERIA2,
                WIREGUARD,
            )

            RoutingProfile.FULL_SPEED -> listOf(
                MASQUE,
                WIREGUARD,
                TOR_WEBTUNNEL,
                TOR_SNOWFLAKE,
                VLESS_REALITY,
                HYSTERIA2,
                VLESS_XHTTP_CDN,
            )
        }
    }
}

enum class DNSProvider(
    val rawValue: String,
    val displayName: String,
    val shortLabel: String,
    val subtitle: String,
    val endpoint: String,
    val dnsIpv4Servers: List<String>,
) {
    CLOUDFLARE_STANDARD(
        rawValue = "cloudflare-doh",
        displayName = "1.1.1.1 Standard",
        shortLabel = "1.1.1.1",
        subtitle = "Private encrypted DNS, unfiltered",
        endpoint = "https://cloudflare-dns.com/dns-query",
        dnsIpv4Servers = listOf("1.1.1.1", "1.0.0.1"),
    ),
    CLOUDFLARE_MALWARE(
        rawValue = "cloudflare-malware",
        displayName = "1.1.1.2 Malware",
        shortLabel = "1.1.1.2",
        subtitle = "Blocks phishing and malware",
        endpoint = "https://security.cloudflare-dns.com/dns-query",
        dnsIpv4Servers = listOf("1.1.1.2", "1.0.0.2"),
    ),
    CLOUDFLARE_FAMILY(
        rawValue = "cloudflare-family",
        displayName = "1.1.1.3 Family",
        shortLabel = "1.1.1.3",
        subtitle = "Blocks malware and adult sites",
        endpoint = "https://family.cloudflare-dns.com/dns-query",
        dnsIpv4Servers = listOf("1.1.1.3", "1.0.0.3"),
    ),
    NEXTDNS(
        rawValue = "nextdns-doh",
        displayName = "NextDNS",
        shortLabel = "NextDNS",
        subtitle = "Encrypted private DNS",
        endpoint = "https://dns.nextdns.io",
        dnsIpv4Servers = listOf("45.90.28.0", "45.90.30.0"),
    ),
    MULLVAD(
        rawValue = "mullvad-doh",
        displayName = "Mullvad DNS",
        shortLabel = "Mullvad",
        subtitle = "No-log Swedish private DNS",
        endpoint = "https://dns.mullvad.net/dns-query",
        dnsIpv4Servers = listOf("194.242.2.2", "194.242.2.3"),
    ),
    QUAD9(
        rawValue = "quad9-doh",
        displayName = "Quad9",
        shortLabel = "Quad9",
        subtitle = "Swiss threat-blocking DNS",
        endpoint = "https://dns.quad9.net/dns-query",
        dnsIpv4Servers = listOf("9.9.9.9", "149.112.112.112"),
    ),
    ADGUARD(
        rawValue = "adguard-doh",
        displayName = "AdGuard DNS",
        shortLabel = "AdGuard",
        subtitle = "Blocks ads and trackers",
        endpoint = "https://dns.adguard-dns.com/dns-query",
        dnsIpv4Servers = listOf("94.140.14.14", "94.140.15.15"),
    ),
    SYSTEM(
        rawValue = "system",
        displayName = "System Default",
        shortLabel = "DNS",
        subtitle = "Use device DNS",
        endpoint = "system",
        dnsIpv4Servers = emptyList(),
    );

    companion object {
        fun fromRawValue(raw: String?): DNSProvider =
            entries.firstOrNull { it.rawValue == raw } ?: CLOUDFLARE_MALWARE
    }
}

data class ServerNode(
    val id: String,
    val name: String,
    val countryCode: String,
    val city: String,
    val endpointHint: String,
    val protocols: List<String>,
    val stealthRecommended: Boolean,
    val freeTier: Boolean,
    val zeroServerCost: Boolean = true,
)

data class BootstrapTactics(
    val handshakeTimeoutMs: Int,
    val staggerDelayMs: Int,
    val tlsFragment: Boolean,
    val replayLastKnownGood: Boolean,
    val autoHotSwapOnNetworkChange: Boolean,
    val fullMaskFailoverOrder: List<String>,
    val fullSpeedFailoverOrder: List<String>,
)

data class BootstrapCatalog(
    val schemaVersion: Int,
    val zeroServerCost: Boolean,
    val bootstrapPlaceholder: Boolean,
    val tactics: BootstrapTactics,
    val servers: List<ServerNode>,
)

data class ImportedProfile(
    val id: String,
    val name: String,
    val host: String,
    val port: Int,
    val vpnProtocol: VPNProtocol,
    val isFullMaskCapable: Boolean,
    val rawConfig: String,
)

enum class ConnectionVisualState {
    DISCONNECTED,
    CONNECTING,
    CONNECTED,
}

sealed interface ConnectionState {
    val visualState: ConnectionVisualState

    data object Disconnected : ConnectionState {
        override val visualState: ConnectionVisualState = ConnectionVisualState.DISCONNECTED
    }

    data class Connecting(
        val attempt: Int,
        val protocolUsed: VPNProtocol,
        val message: String,
    ) : ConnectionState {
        override val visualState: ConnectionVisualState = ConnectionVisualState.CONNECTING
    }

    data class Connected(
        val sinceEpochMs: Long,
        val routeName: String,
        val protocolUsed: VPNProtocol,
        val activeStop: MasterStop,
    ) : ConnectionState {
        override val visualState: ConnectionVisualState = ConnectionVisualState.CONNECTED
    }

    data class Error(
        val message: String,
        /** The kill switch is holding traffic back until the VPN reconnects or is turned off. */
        val blocksInternet: Boolean = false,
    ) : ConnectionState {
        override val visualState: ConnectionVisualState = ConnectionVisualState.DISCONNECTED
    }
}

data class InstalledAppInfo(
    val packageName: String,
    val label: String,
    val isSystemApp: Boolean,
)
