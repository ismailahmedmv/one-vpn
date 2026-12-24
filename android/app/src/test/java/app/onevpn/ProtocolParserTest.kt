package app.onevpn

import app.onevpn.data.ProfileParseException
import app.onevpn.data.ProtocolParser
import app.onevpn.model.VPNProtocol
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolParserTest {

    @Test
    fun parsesVlessReality() {
        val uri =
            "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&type=tcp#Tokyo-Reality"
        val parsed = ProtocolParser.parse(uri)
        assertEquals(VPNProtocol.VLESS_REALITY, parsed.vpnProtocol)
        assertEquals("relay.example", parsed.host)
        assertEquals(443, parsed.port)
        assertTrue(parsed.isFullMaskCapable)
        assertEquals("Tokyo Reality", parsed.name)
    }

    @Test
    fun parsesVlessXhttpCdnAndDefaultPort() {
        val uri =
            "vless://11111111-2222-3333-4444-555555555555@cdn.example?security=tls&type=xhttp#Edge%20Node"
        val parsed = ProtocolParser.parse(uri)
        assertEquals(VPNProtocol.VLESS_XHTTP_CDN, parsed.vpnProtocol)
        assertEquals("cdn.example", parsed.host)
        assertEquals(443, parsed.port)
        assertTrue(parsed.isFullMaskCapable)
        assertEquals("Edge Node", parsed.name)
    }

    @Test(expected = ProfileParseException.MissingField::class)
    fun rejectsRealityWithoutPublicKey() {
        val bad =
            "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=example.com"
        ProtocolParser.parse(bad)
    }

    @Test
    fun parsesHysteria2BothSchemes() {
        val hy2 = ProtocolParser.parse("hy2://secret@hy.example:8443?sni=hy.example#Edge-Hy2")
        assertEquals(VPNProtocol.HYSTERIA2, hy2.vpnProtocol)
        assertEquals("hy.example", hy2.host)
        assertEquals(8443, hy2.port)
        assertTrue(hy2.isFullMaskCapable)
        assertEquals("Edge Hy2", hy2.name)

        val hysteria2 = ProtocolParser.parse("hysteria2://secret@edge2.example#Zurich_Relay")
        assertEquals(VPNProtocol.HYSTERIA2, hysteria2.vpnProtocol)
        assertEquals("edge2.example", hysteria2.host)
        assertEquals(443, hysteria2.port)
        assertEquals("Zurich Relay", hysteria2.name)
    }

    @Test
    fun parsesWireGuardIniAndIpv6() {
        val wg = """
            [Interface]
            PrivateKey = abc
            [Peer]
            PublicKey = def
            Endpoint = 198.51.100.10:51820
        """.trimIndent()
        val parsed = ProtocolParser.parse(wg)
        assertEquals(VPNProtocol.WIREGUARD, parsed.vpnProtocol)
        assertEquals("198.51.100.10", parsed.host)
        assertEquals(51820, parsed.port)
        assertFalse(parsed.isFullMaskCapable)

        val wgIpv6 = """
            [Interface]
            PrivateKey = abc
            [Peer]
            PublicKey = def
            Endpoint = [2001:db8::1]:51821
        """.trimIndent()
        val parsedV6 = ProtocolParser.parse(wgIpv6)
        assertEquals("2001:db8::1", parsedV6.host)
        assertEquals(51821, parsedV6.port)
    }

    @Test
    fun parsesOpenVpnConfig() {
        val ovpn = """
            client
            dev tun
            proto udp
            remote de100.example-vpn.net 1194
        """.trimIndent()
        val parsed = ProtocolParser.parse(ovpn)
        assertEquals(VPNProtocol.OPENVPN, parsed.vpnProtocol)
        assertEquals("de100.example-vpn.net", parsed.host)
        assertEquals(1194, parsed.port)
        assertFalse(parsed.isFullMaskCapable)
    }

    @Test(expected = ProfileParseException.Empty::class)
    fun rejectsBlankInput() {
        ProtocolParser.parse("   \n  ")
    }

    @Test(expected = ProfileParseException.UnsupportedFormat::class)
    fun rejectsUnsupportedInput() {
        ProtocolParser.parse("https://example.com/not-a-vpn")
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsOpenVpnScriptDirectives() {
        val malicious = """
            client
            dev tun
            remote relay.example 1194
            script-security 2
            up /bin/sh
        """.trimIndent()
        ProtocolParser.parse(malicious)
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsWireGuardHookDirectives() {
        val malicious = """
            [Interface]
            PrivateKey = abc
            PostUp = /bin/sh -c id
            [Peer]
            PublicKey = def
            Endpoint = 198.51.100.10:51820
        """.trimIndent()
        ProtocolParser.parse(malicious)
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsLoopbackEndpointHosts() {
        ProtocolParser.parse("hy2://secret@127.0.0.1:8443#Local")
    }

    @Test(expected = ProfileParseException.MissingField::class)
    fun rejectsInvalidOpenVpnPort() {
        val badPort = """
            client
            remote relay.example notaport
        """.trimIndent()
        ProtocolParser.parse(badPort)
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsSecondOpenVpnLoopbackRemoteAndManagementDirective() {
        val secondaryLoopback = """
            client
            remote valid.example.net 1194
            remote 127.0.0.1 1194
        """.trimIndent()
        ProtocolParser.parse(secondaryLoopback)
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsOpenVpnManagementDirective() {
        val mgmt = "client\nremote\tvalid.example.net\t1194\nmanagement 127.0.0.1 7505"
        ProtocolParser.parse(mgmt)
    }

    @Test
    fun parsesTabDelimitedOpenVpnRemote() {
        val parsed = ProtocolParser.parse("client\nremote\ttab.example.net\t1195")
        assertEquals("tab.example.net", parsed.host)
        assertEquals(1195, parsed.port)
    }

    @Test(expected = ProfileParseException.MissingField::class)
    fun rejectsUnbracketedIpv6WireGuardEndpoint() {
        val badWg = """
            [Interface]
            PrivateKey = abc
            [Peer]
            PublicKey = def
            Endpoint = 2001:db8::1
        """.trimIndent()
        ProtocolParser.parse(badWg)
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsIpv6LinkLocalAndIpv4MappedLoopback() {
        ProtocolParser.parse("hy2://secret@[febf::1]:8443#LinkLocal")
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsIpv4MappedLoopbackAndZeroNetAndShellChars() {
        ProtocolParser.parse("hy2://secret@[::ffff:127.0.0.1]:8443#Mapped")
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsZeroSlash8Endpoint() {
        ProtocolParser.parse("hy2://secret@0.1.2.3:8443#ZeroNet")
    }

    @Test(expected = ProfileParseException.UnsafeConfig::class)
    fun rejectsShellMetacharactersInOpenVpnHost() {
        ProtocolParser.parse("client\nremote relay.example;id 1194")
    }
}
