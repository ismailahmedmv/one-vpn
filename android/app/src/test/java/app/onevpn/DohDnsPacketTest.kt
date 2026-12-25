package app.onevpn

import app.onevpn.vpn.DohDnsPacket
import app.onevpn.vpn.LocalFallbackTunnelAdapter
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DohDnsPacketTest {

    private fun buildTestDnsQuery(domain: String, txId: Int = 0x1A2B): ByteArray {
        val out = ArrayList<Byte>()
        // Header (12 bytes)
        out.add(((txId ushr 8) and 0xFF).toByte())
        out.add((txId and 0xFF).toByte())
        out.add(0x01) // RD=1
        out.add(0x00)
        out.add(0x00); out.add(0x01) // QDCOUNT=1
        out.add(0x00); out.add(0x00) // ANCOUNT=0
        out.add(0x00); out.add(0x00) // NSCOUNT=0
        out.add(0x00); out.add(0x00) // ARCOUNT=0
        for (label in domain.split(".")) {
            val bytes = label.toByteArray(Charsets.US_ASCII)
            out.add(bytes.size.toByte())
            bytes.forEach { out.add(it) }
        }
        out.add(0x00) // terminator
        out.add(0x00); out.add(0x01) // QTYPE=A
        out.add(0x00); out.add(0x01) // QCLASS=IN
        return out.toByteArray()
    }

    private fun buildIpv4UdpPacket(
        srcIp: ByteArray,
        dstIp: ByteArray,
        srcPort: Int,
        dstPort: Int,
        payload: ByteArray,
        protocol: Int = 17,
    ): ByteArray {
        val udpLen = 8 + payload.size
        val totalLen = 20 + udpLen
        val pkt = ByteArray(totalLen)
        pkt[0] = 0x45.toByte()
        pkt[2] = ((totalLen ushr 8) and 0xFF).toByte()
        pkt[3] = (totalLen and 0xFF).toByte()
        pkt[8] = 64.toByte()
        pkt[9] = protocol.toByte()
        System.arraycopy(srcIp, 0, pkt, 12, 4)
        System.arraycopy(dstIp, 0, pkt, 16, 4)
        pkt[20] = ((srcPort ushr 8) and 0xFF).toByte()
        pkt[21] = (srcPort and 0xFF).toByte()
        pkt[22] = ((dstPort ushr 8) and 0xFF).toByte()
        pkt[23] = (dstPort and 0xFF).toByte()
        pkt[24] = ((udpLen ushr 8) and 0xFF).toByte()
        pkt[25] = (udpLen and 0xFF).toByte()
        System.arraycopy(payload, 0, pkt, 28, payload.size)
        return pkt
    }

    @Test
    fun parsesValidUdpDnsQueryAndExtractsDomain() {
        val dns = buildTestDnsQuery("example.com")
        val srcIp = byteArrayOf(10, 8, 0, 2)
        val dstIp = byteArrayOf(1, 1, 1, 2)
        val packet = buildIpv4UdpPacket(srcIp, dstIp, srcPort = 51234, dstPort = 53, payload = dns)

        val parsed = DohDnsPacket.parseUdpDnsQuery(packet, packet.size)
        assertNotNull(parsed)
        assertEquals("example.com", parsed!!.queryName)
        assertEquals(51234, parsed.srcPort)
        assertEquals(53, parsed.dstPort)
        assertArrayEquals(srcIp, parsed.srcIp)
        assertArrayEquals(dstIp, parsed.dstIp)
        assertArrayEquals(dns, parsed.dnsPayload)
    }

    @Test
    fun rejectsNonUdpNon53AndTruncatedPackets() {
        val dns = buildTestDnsQuery("example.com")
        val srcIp = byteArrayOf(10, 8, 0, 2)
        val dstIp = byteArrayOf(1, 1, 1, 2)

        // TCP packet (protocol 6)
        val tcpPkt = buildIpv4UdpPacket(srcIp, dstIp, 51234, 53, dns, protocol = 6)
        assertNull(DohDnsPacket.parseUdpDnsQuery(tcpPkt))

        // UDP to port 443
        val non53Pkt = buildIpv4UdpPacket(srcIp, dstIp, 51234, 443, dns)
        assertNull(DohDnsPacket.parseUdpDnsQuery(non53Pkt))

        // Truncated packet
        assertNull(DohDnsPacket.parseUdpDnsQuery(ByteArray(12)))
    }

    @Test
    fun buildsValidNxDomainAndResponsePacketChecksums() {
        val dns = buildTestDnsQuery("ads.example.net", txId = 0x42CD)
        val nx = DohDnsPacket.buildNxDomainResponse(dns)
        assertEquals(0x42, nx[0].toInt() and 0xFF)
        assertEquals(0xCD, nx[1].toInt() and 0xFF)
        // QR=1, RD=1 -> 0x81; RA=1, RCODE=3 (NXDOMAIN) -> 0x83
        assertEquals(0x81, nx[2].toInt() and 0xFF)
        assertEquals(0x83, nx[3].toInt() and 0xFF)
        assertEquals(0x01, nx[5].toInt() and 0xFF) // QDCOUNT=1
        assertEquals(0x00, nx[7].toInt() and 0xFF) // ANCOUNT=0

        val srcIp = byteArrayOf(10, 8, 0, 2)
        val dstIp = byteArrayOf(1, 1, 1, 2)
        val query = DohDnsPacket.parseUdpDnsQuery(buildIpv4UdpPacket(srcIp, dstIp, 54321, 53, dns))!!
        val resp = DohDnsPacket.buildUdpDnsResponse(query, nx)

        // Swapped src/dst IPs and ports
        assertArrayEquals(dstIp, resp.copyOfRange(12, 16))
        assertArrayEquals(srcIp, resp.copyOfRange(16, 20))
        assertEquals(53, DohDnsPacket.readUInt16(resp, 20))
        assertEquals(54321, DohDnsPacket.readUInt16(resp, 22))

        // IPv4 header checksum validates to 0
        assertEquals(0, DohDnsPacket.ipv4Checksum(resp, 0, 20))

        // UDP checksum matches computed value
        val udpLen = DohDnsPacket.readUInt16(resp, 24)
        val storedUdpSum = DohDnsPacket.readUInt16(resp, 26)
        val expectedUdpSum = DohDnsPacket.udpIpv4Checksum(resp, 20, udpLen, dstIp, srcIp)
        assertEquals(if (expectedUdpSum == 0) 0xFFFF else expectedUdpSum, storedUdpSum)
        assertTrue(udpLen > 8)
    }

    @Test
    fun localFallbackAdapterDoesNotForwardPackets() {
        assertFalse(LocalFallbackTunnelAdapter().forwardsPackets)
    }
}
