package app.onevpn.vpn

/**
 * Parsed IPv4/UDP DNS query read directly from the Android TUN interface.
 * Pure Kotlin with zero Android dependencies so packet math is verified in JVM tests.
 */
class UdpDnsQuery(
    val srcIp: ByteArray,
    val dstIp: ByteArray,
    val srcPort: Int,
    val dstPort: Int,
    val dnsPayload: ByteArray,
    val queryName: String?,
)

object DohDnsPacket {
    private const val IP_PROTOCOL_UDP = 17
    private const val DNS_PORT = 53
    private const val MIN_IPV4_HEADER = 20
    private const val UDP_HEADER_SIZE = 8
    private const val DNS_HEADER_SIZE = 12

    fun parseUdpDnsQuery(packet: ByteArray, length: Int = packet.size): UdpDnsQuery? {
        if (length < MIN_IPV4_HEADER + UDP_HEADER_SIZE + DNS_HEADER_SIZE || length > packet.size) {
            return null
        }

        val versionIhl = packet[0].toInt() and 0xFF
        val version = versionIhl ushr 4
        if (version != 4) return null

        val ihl = (versionIhl and 0x0F) * 4
        if (ihl < MIN_IPV4_HEADER || length < ihl + UDP_HEADER_SIZE + DNS_HEADER_SIZE) {
            return null
        }

        val protocol = packet[9].toInt() and 0xFF
        if (protocol != IP_PROTOCOL_UDP) return null

        val totalLength = readUInt16(packet, 2)
        val effectiveLength = minOf(length, totalLength)
        if (totalLength < ihl + UDP_HEADER_SIZE + DNS_HEADER_SIZE || effectiveLength < ihl + UDP_HEADER_SIZE + DNS_HEADER_SIZE) {
            return null
        }

        val srcPort = readUInt16(packet, ihl)
        val dstPort = readUInt16(packet, ihl + 2)
        if (dstPort != DNS_PORT) return null

        val udpLength = readUInt16(packet, ihl + 4)
        if (udpLength < UDP_HEADER_SIZE + DNS_HEADER_SIZE || ihl + udpLength > effectiveLength) {
            return null
        }

        val dnsOffset = ihl + UDP_HEADER_SIZE
        val dnsLen = udpLength - UDP_HEADER_SIZE
        val srcIp = packet.copyOfRange(12, 16)
        val dstIp = packet.copyOfRange(16, 20)
        val dnsPayload = packet.copyOfRange(dnsOffset, dnsOffset + dnsLen)
        val queryName = extractQueryName(dnsPayload)

        return UdpDnsQuery(
            srcIp = srcIp,
            dstIp = dstIp,
            srcPort = srcPort,
            dstPort = dstPort,
            dnsPayload = dnsPayload,
            queryName = queryName,
        )
    }

    /**
     * Synthesizes a valid RFC 1035 NXDOMAIN DNS response matching the query's
     * transaction ID and question section (used for optional ad/tracker blocking).
     */
    fun buildNxDomainResponse(dnsQuery: ByteArray): ByteArray {
        if (dnsQuery.size < DNS_HEADER_SIZE) return dnsQuery.copyOf()

        val qdCount = readUInt16(dnsQuery, 4)
        var offset = DNS_HEADER_SIZE
        for (i in 0 until qdCount) {
            val next = skipDnsName(dnsQuery, offset) ?: return dnsQuery.copyOf()
            if (next + 4 > dnsQuery.size) return dnsQuery.copyOf()
            offset = next + 4
        }

        val out = ByteArray(offset)
        // Copy transaction ID.
        out[0] = dnsQuery[0]
        out[1] = dnsQuery[1]
        // Flags: QR=1 (response), preserve RD bit, set RA=1, RCODE=3 (NXDOMAIN).
        val rd = dnsQuery[2].toInt() and 0x01
        out[2] = (0x80 or rd).toByte()
        out[3] = (0x80 or 0x03).toByte()
        // QDCOUNT = qdCount, ANCOUNT/NSCOUNT/ARCOUNT = 0.
        out[4] = dnsQuery[4]
        out[5] = dnsQuery[5]
        // Copy question section verbatim.
        if (offset > DNS_HEADER_SIZE) {
            System.arraycopy(dnsQuery, DNS_HEADER_SIZE, out, DNS_HEADER_SIZE, offset - DNS_HEADER_SIZE)
        }
        return out
    }

    /**
     * Wraps a DNS wire response in an IPv4/UDP packet addressed back to the original
     * requester with valid RFC 791 IPv4 header checksum and RFC 768 UDP checksum.
     */
    fun buildUdpDnsResponse(query: UdpDnsQuery, dnsResponse: ByteArray): ByteArray {
        val udpLength = UDP_HEADER_SIZE + dnsResponse.size
        val totalLength = MIN_IPV4_HEADER + udpLength
        val out = ByteArray(totalLength)

        // IPv4 header (20 bytes, no options)
        out[0] = 0x45.toByte() // Version 4, IHL 5
        out[1] = 0x00
        writeUInt16(out, 2, totalLength)
        writeUInt16(out, 4, 0) // Identification
        writeUInt16(out, 6, 0x4000) // Don't Fragment
        out[8] = 64.toByte() // TTL
        out[9] = IP_PROTOCOL_UDP.toByte()
        // Checksum filled below at bytes 10..11
        // Swap source and destination IPs
        System.arraycopy(query.dstIp, 0, out, 12, 4)
        System.arraycopy(query.srcIp, 0, out, 16, 4)
        val ipChecksum = ipv4Checksum(out, 0, MIN_IPV4_HEADER)
        writeUInt16(out, 10, ipChecksum)

        // UDP header (8 bytes) — swap source and destination ports
        writeUInt16(out, MIN_IPV4_HEADER, query.dstPort)
        writeUInt16(out, MIN_IPV4_HEADER + 2, query.srcPort)
        writeUInt16(out, MIN_IPV4_HEADER + 4, udpLength)
        // Payload
        System.arraycopy(dnsResponse, 0, out, MIN_IPV4_HEADER + UDP_HEADER_SIZE, dnsResponse.size)
        val udpSum = udpIpv4Checksum(out, MIN_IPV4_HEADER, udpLength, query.dstIp, query.srcIp)
        writeUInt16(out, MIN_IPV4_HEADER + 6, if (udpSum == 0) 0xFFFF else udpSum)

        return out
    }

    internal fun extractQueryName(dns: ByteArray): String? {
        if (dns.size <= DNS_HEADER_SIZE) return null
        val qdCount = readUInt16(dns, 4)
        if (qdCount == 0) return null

        val labels = ArrayList<String>()
        var offset = DNS_HEADER_SIZE
        var jumps = 0
        while (offset < dns.size && jumps < 64) {
            val len = dns[offset].toInt() and 0xFF
            if (len == 0) {
                return if (labels.isEmpty()) null else labels.joinToString(".")
            }
            // Reject compression pointers in the question section for safety.
            if ((len and 0xC0) != 0) return null
            if (len > 63 || offset + 1 + len > dns.size) return null
            labels.add(String(dns, offset + 1, len, Charsets.US_ASCII))
            offset += 1 + len
            jumps++
        }
        return null
    }

    private fun skipDnsName(dns: ByteArray, startOffset: Int): Int? {
        var offset = startOffset
        var steps = 0
        while (offset < dns.size && steps < 128) {
            val len = dns[offset].toInt() and 0xFF
            if (len == 0) return offset + 1
            if ((len and 0xC0) == 0xC0) {
                return if (offset + 2 <= dns.size) offset + 2 else null
            }
            if ((len and 0xC0) != 0) return null
            if (len > 63 || offset + 1 + len > dns.size) return null
            offset += 1 + len
            steps++
        }
        return null
    }

    internal fun ipv4Checksum(data: ByteArray, offset: Int, length: Int): Int {
        var sum = 0
        var i = offset
        val end = offset + length
        while (i + 1 < end) {
            sum += readUInt16(data, i)
            i += 2
        }
        if (i < end) {
            sum += (data[i].toInt() and 0xFF) shl 8
        }
        while ((sum ushr 16) != 0) {
            sum = (sum and 0xFFFF) + (sum ushr 16)
        }
        return sum.inv() and 0xFFFF
    }

    internal fun udpIpv4Checksum(
        packet: ByteArray,
        udpOffset: Int,
        udpLength: Int,
        srcIp: ByteArray,
        dstIp: ByteArray,
    ): Int {
        var sum = 0
        // IPv4 pseudo-header
        sum += readUInt16(srcIp, 0)
        sum += readUInt16(srcIp, 2)
        sum += readUInt16(dstIp, 0)
        sum += readUInt16(dstIp, 2)
        sum += IP_PROTOCOL_UDP
        sum += udpLength

        // UDP header + payload (skip existing checksum at udpOffset + 6..7)
        var i = 0
        while (i + 1 < udpLength) {
            val word = if (i == 6) 0 else readUInt16(packet, udpOffset + i)
            sum += word
            i += 2
        }
        if (i < udpLength) {
            sum += (packet[udpOffset + i].toInt() and 0xFF) shl 8
        }
        while ((sum ushr 16) != 0) {
            sum = (sum and 0xFFFF) + (sum ushr 16)
        }
        return sum.inv() and 0xFFFF
    }

    internal fun readUInt16(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)

    private fun writeUInt16(data: ByteArray, offset: Int, value: Int) {
        data[offset] = ((value ushr 8) and 0xFF).toByte()
        data[offset + 1] = (value and 0xFF).toByte()
    }
}
