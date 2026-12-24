package app.onevpn.data

import app.onevpn.model.ImportedProfile
import app.onevpn.model.VPNProtocol
import java.io.ByteArrayOutputStream
import java.net.URI
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.UUID

sealed class ProfileParseException(message: String) : IllegalArgumentException(message) {
    data object Empty : ProfileParseException("Paste a configuration before importing.")
    data object UnsupportedFormat : ProfileParseException(
        "Supported formats: .ovpn, WireGuard (.conf / INI), vless://, hysteria2://, or hy2://."
    )
    data object InvalidUrl : ProfileParseException("The link could not be parsed.")
    class MissingField(val field: String) : ProfileParseException("Missing required field: $field.")
    class UnsafeConfig(val reason: String) : ProfileParseException("Unsafe configuration rejected: $reason.")
}

/**
 * Validates and parses user-supplied `vless://`, `hysteria2://`, `hy2://`,
 * WireGuard INI (`.conf`), and OpenVPN (`.ovpn`) profiles.
 */
object ProtocolParser {

    fun parse(rawInput: String): ImportedProfile {
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) throw ProfileParseException.Empty

        val lower = trimmed.lowercase(Locale.ROOT)
        return when {
            lower.startsWith("vless://") -> parseVless(trimmed)
            lower.startsWith("hysteria2://") || lower.startsWith("hy2://") -> parseHysteria2(trimmed)
            trimmed.contains("[Interface]") && trimmed.contains("[Peer]") -> parseWireGuard(trimmed)
            lower.contains("client") && (lower.contains("remote ") || lower.contains("remote\t")) -> parseOpenVpn(trimmed)
            else -> throw ProfileParseException.UnsupportedFormat
        }
    }

    private fun parseVless(raw: String): ImportedProfile {
        val parsed = parseUriSafe(raw)
        val host = parsed.host?.trim('[', ']')?.takeIf { it.isNotEmpty() }
            ?: throw ProfileParseException.InvalidUrl
        validateEndpointHost(host)
        if (parsed.rawUserInfo.isNullOrEmpty()) {
            throw ProfileParseException.MissingField("UUID")
        }
        val port = extractPort(raw, parsed)
        if (port !in 1..65535) {
            throw ProfileParseException.MissingField("valid port")
        }

        val params = parseQueryParams(parsed.rawQuery)
        val security = params["security"]?.lowercase(Locale.ROOT).orEmpty()
        val transport = params["type"]?.lowercase(Locale.ROOT).orEmpty().ifEmpty { "tcp" }
        val isReality = security == "reality"
        if (isReality && (params["pbk"].isNullOrEmpty() || params["sni"].isNullOrEmpty())) {
            throw ProfileParseException.MissingField("pbk and sni for Reality")
        }

        val isCdn = transport == "xhttp" || transport == "ws"
        val protocol = if (isCdn) VPNProtocol.VLESS_XHTTP_CDN else VPNProtocol.VLESS_REALITY
        val stealthCapable = isReality || isCdn
        val name = decodedFragment(parsed.rawFragment) ?: "VLESS · $host"
        return ImportedProfile(
            id = newCustomId(),
            name = name,
            host = host,
            port = port,
            vpnProtocol = protocol,
            isFullMaskCapable = stealthCapable,
            rawConfig = raw,
        )
    }

    private fun parseHysteria2(raw: String): ImportedProfile {
        val parsed = parseUriSafe(raw)
        val host = parsed.host?.trim('[', ']')?.takeIf { it.isNotEmpty() }
            ?: throw ProfileParseException.InvalidUrl
        validateEndpointHost(host)
        val port = extractPort(raw, parsed)
        if (port !in 1..65535) {
            throw ProfileParseException.MissingField("valid port")
        }
        val name = decodedFragment(parsed.rawFragment) ?: "Hysteria 2 · $host"
        return ImportedProfile(
            id = newCustomId(),
            name = name,
            host = host,
            port = port,
            vpnProtocol = VPNProtocol.HYSTERIA2,
            isFullMaskCapable = true,
            rawConfig = raw,
        )
    }

    private fun parseWireGuard(raw: String): ImportedProfile {
        val values = mutableMapOf<String, String>()
        for (line in raw.lineSequence()) {
            val clean = line.trim()
            if (clean.isEmpty() || clean.startsWith("#") || clean.startsWith("[")) continue
            val eqIndex = clean.indexOf('=')
            if (eqIndex > 0) {
                val key = clean.substring(0, eqIndex).trim().lowercase(Locale.ROOT)
                if (key in FORBIDDEN_WG_DIRECTIVES) {
                    throw ProfileParseException.UnsafeConfig("WireGuard hook directive '$key' is not allowed")
                }
                val value = clean.substring(eqIndex + 1).trim()
                values[key] = value
            }
        }
        if (values["privatekey"].isNullOrEmpty()) {
            throw ProfileParseException.MissingField("PrivateKey")
        }
        if (values["publickey"].isNullOrEmpty()) {
            throw ProfileParseException.MissingField("PublicKey")
        }
        val endpoint = values["endpoint"]?.takeIf { it.isNotEmpty() }
            ?: throw ProfileParseException.MissingField("Endpoint")

        val host: String
        val port: Int
        if (endpoint.startsWith("[")) {
            val closeBracket = endpoint.indexOf(']')
            if (closeBracket <= 1) {
                throw ProfileParseException.MissingField("valid Endpoint")
            }
            host = endpoint.substring(1, closeBracket).trim()
            val remainder = endpoint.substring(closeBracket + 1).trim()
            port = when {
                remainder.isEmpty() -> 51820
                remainder.startsWith(":") -> remainder.substring(1).trim().toIntOrNull() ?: -1
                else -> -1
            }
        } else {
            val colonCount = endpoint.count { it == ':' }
            when {
                colonCount > 1 -> throw ProfileParseException.MissingField("bracketed IPv6 Endpoint")
                colonCount == 1 -> {
                    val idx = endpoint.indexOf(':')
                    host = endpoint.substring(0, idx).trim()
                    port = endpoint.substring(idx + 1).trim().toIntOrNull() ?: -1
                }

                else -> {
                    host = endpoint.trim()
                    port = 51820
                }
            }
        }
        if (host.isEmpty() || port !in 1..65535) {
            throw ProfileParseException.MissingField("valid Endpoint")
        }
        validateEndpointHost(host)

        return ImportedProfile(
            id = newCustomId(),
            name = "WireGuard · $host",
            host = host,
            port = port,
            vpnProtocol = VPNProtocol.WIREGUARD,
            isFullMaskCapable = false,
            rawConfig = raw,
        )
    }

    private fun parseOpenVpn(raw: String): ImportedProfile {
        var host = ""
        var port = 1194
        for (line in raw.lineSequence()) {
            val clean = line.trim()
            if (clean.isEmpty() || clean.startsWith("#") || clean.startsWith(";")) continue
            val parts = clean.split(Regex("[ \\t]+"))
            val directive = parts[0].lowercase(Locale.ROOT)
            if (directive in FORBIDDEN_OPENVPN_DIRECTIVES) {
                throw ProfileParseException.UnsafeConfig("OpenVPN directive '$directive' is not allowed")
            }
            if (directive == "remote") {
                if (parts.size < 2) {
                    throw ProfileParseException.MissingField("remote host")
                }
                val candidateHost = parts[1]
                validateEndpointHost(candidateHost)
                var candidatePort = 1194
                if (parts.size >= 3) {
                    val parsedPort = parts[2].toIntOrNull()
                    if (parsedPort == null || parsedPort !in 1..65535) {
                        throw ProfileParseException.MissingField("valid port")
                    }
                    candidatePort = parsedPort
                }
                if (host.isEmpty()) {
                    host = candidateHost
                    port = candidatePort
                }
            }
        }
        if (host.isEmpty()) {
            throw ProfileParseException.MissingField("remote host")
        }
        return ImportedProfile(
            id = newCustomId(),
            name = "OpenVPN · $host",
            host = host,
            port = port,
            vpnProtocol = VPNProtocol.OPENVPN,
            isFullMaskCapable = false,
            rawConfig = raw,
        )
    }

    private fun validateEndpointHost(host: String) {
        if (host.any { it.isWhitespace() || it.code < 0x20 || it.code == 0x7F || it in SHELL_METACHARS }) {
            throw ProfileParseException.UnsafeConfig("host contains invalid or disallowed characters")
        }
        val lower = host.lowercase(Locale.ROOT).trimEnd('.')
        val mappedV4 = when {
            lower.startsWith("::ffff:") -> lower.removePrefix("::ffff:")
            lower.startsWith("0:0:0:0:0:ffff:") -> lower.removePrefix("0:0:0:0:0:ffff:")
            else -> null
        }
        val isBlockedMappedV4 = mappedV4 != null && (
            mappedV4.startsWith("127.") ||
                mappedV4.startsWith("169.254.") ||
                mappedV4.startsWith("0.") ||
                mappedV4.startsWith("7f") ||
                mappedV4.startsWith("a9fe:") ||
                mappedV4.startsWith("0:") ||
                mappedV4 == "0"
            )
        val isBlocked = lower == "localhost" ||
            lower.endsWith(".localhost") ||
            lower.startsWith("0.") ||
            lower == "::" ||
            lower == "::1" ||
            lower == "0:0:0:0:0:0:0:1" ||
            lower.startsWith("127.") ||
            lower.startsWith("169.254.") ||
            IPV6_LINK_LOCAL_REGEX.containsMatchIn(lower) ||
            isBlockedMappedV4
        if (isBlocked) {
            throw ProfileParseException.UnsafeConfig("loopback, unspecified, or link-local endpoint host '$host'")
        }
    }

    private val SHELL_METACHARS = setOf('/', '\\', ';', '|', '$', '`', '"', '\'')
    private val IPV6_LINK_LOCAL_REGEX = Regex("^fe[89ab][0-9a-f]:")

    private val FORBIDDEN_OPENVPN_DIRECTIVES = setOf(
        "script-security",
        "up",
        "down",
        "route-up",
        "route-pre-down",
        "up-restart",
        "ipchange",
        "client-connect",
        "client-disconnect",
        "tls-verify",
        "auth-user-pass-verify",
        "learn-address",
        "plugin",
        "management",
    )

    private val FORBIDDEN_WG_DIRECTIVES = setOf(
        "preup",
        "postup",
        "predown",
        "postdown",
    )

    private fun parseUriSafe(raw: String): URI {
        val hashIndex = raw.indexOf('#')
        val sanitized = if (hashIndex >= 0) {
            val prefix = raw.substring(0, hashIndex)
            val fragment = raw.substring(hashIndex + 1).replace(" ", "%20")
            "$prefix#$fragment"
        } else {
            raw
        }
        return try {
            URI(sanitized)
        } catch (_: Exception) {
            throw ProfileParseException.InvalidUrl
        }
    }

    private fun extractPort(raw: String, uri: URI): Int {
        if (uri.port != -1) return uri.port
        val authority = uri.rawAuthority ?: return 443
        val hostPart = authority.substringAfter('@', authority)
        val colonIdx = hostPart.lastIndexOf(':')
        if (colonIdx > 0 && (!hostPart.startsWith("[") || hostPart.indexOf(']') < colonIdx)) {
            return hostPart.substring(colonIdx + 1).toIntOrNull() ?: -1
        }
        return 443
    }

    private fun parseQueryParams(rawQuery: String?): Map<String, String> {
        if (rawQuery.isNullOrEmpty()) return emptyMap()
        val result = linkedMapOf<String, String>()
        for (pair in rawQuery.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            val key = if (eq >= 0) pair.substring(0, eq) else pair
            val value = if (eq >= 0) pair.substring(eq + 1) else ""
            result[percentDecode(key).lowercase(Locale.ROOT)] = percentDecode(value)
        }
        return result
    }

    private fun decodedFragment(rawFragment: String?): String? {
        if (rawFragment.isNullOrEmpty()) return null
        val decoded = percentDecode(rawFragment)
            .replace('-', ' ')
            .replace('_', ' ')
            .trim()
        return decoded.takeIf { it.isNotEmpty() }
    }

    private fun percentDecode(input: String): String {
        val out = ByteArrayOutputStream(input.length)
        var i = 0
        while (i < input.length) {
            val c = input[i]
            if (c == '%' && i + 2 < input.length) {
                val hex = input.substring(i + 1, i + 3).toIntOrNull(16)
                if (hex != null) {
                    out.write(hex)
                    i += 3
                    continue
                }
            }
            out.write(c.toString().toByteArray(StandardCharsets.UTF_8))
            i++
        }
        return String(out.toByteArray(), StandardCharsets.UTF_8)
    }

    private fun newCustomId(): String =
        "custom-${UUID.randomUUID().toString().take(8)}"
}
