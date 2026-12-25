package onevpncore

import (
	_ "embed"
	"encoding/binary"
	"net/netip"
	"strings"
	"sync"

	"github.com/Diniboy1123/usque/api"
)

//go:embed lists/ad-domains.txt
var embeddedAdDomains string

//go:embed lists/tracker-domains.txt
var embeddedTrackerDomains string

var (
	blocklistsOnce sync.Once
	adDomainSet    map[string]struct{}
	trackerSet     map[string]struct{}
)

func loadBlocklists() {
	blocklistsOnce.Do(func() {
		adDomainSet = parseDomainList(embeddedAdDomains)
		trackerSet = parseDomainList(embeddedTrackerDomains)
	})
}

func parseDomainList(raw string) map[string]struct{} {
	set := make(map[string]struct{})
	for _, line := range strings.Split(raw, "\n") {
		d := strings.TrimSpace(line)
		if d == "" || strings.HasPrefix(d, "#") {
			continue
		}
		d = strings.TrimSuffix(strings.ToLower(d), ".")
		if d != "" {
			set[d] = struct{}{}
		}
	}
	return set
}

// shouldBlockDomain checks domain and all parent suffixes in O(labels) time.
func shouldBlockDomain(domain string, blockAds, blockTrackers bool) bool {
	if !blockAds && !blockTrackers {
		return false
	}
	loadBlocklists()
	clean := strings.TrimSuffix(strings.ToLower(strings.TrimSpace(domain)), ".")
	clean = strings.TrimPrefix(clean, "www.")
	if clean == "" {
		return false
	}
	candidate := clean
	for {
		if blockAds {
			if _, ok := adDomainSet[candidate]; ok {
				return true
			}
		}
		if blockTrackers {
			if _, ok := trackerSet[candidate]; ok {
				return true
			}
		}
		dot := strings.IndexByte(candidate, '.')
		if dot < 0 || dot+1 >= len(candidate) {
			break
		}
		candidate = candidate[dot+1:]
	}
	return false
}

// filteringTunnelDevice wraps an api.TunnelDevice and intercepts outbound
// IPv4/IPv6 UDP port 53 DNS queries matching configured ad/tracker blocklists,
// replying locally with a synthesized NXDOMAIN packet so blocked queries never
// leave the tunnel.
type filteringTunnelDevice struct {
	inner         api.TunnelDevice
	blockAds      bool
	blockTrackers bool
	scratch       [2048]byte
}

func newFilteringTunnelDevice(inner api.TunnelDevice, blockAds, blockTrackers bool) *filteringTunnelDevice {
	loadBlocklists()
	return &filteringTunnelDevice{
		inner:         inner,
		blockAds:      blockAds,
		blockTrackers: blockTrackers,
	}
}

func (d *filteringTunnelDevice) ReadPacket(buf []byte) (int, error) {
	for {
		n, err := d.inner.ReadPacket(buf)
		if err != nil {
			return n, err
		}
		if n <= 0 {
			continue
		}
		pkt := buf[:n]
		if qname, ok := parseDNSQueryName(pkt); ok && shouldBlockDomain(qname, d.blockAds, d.blockTrackers) {
			if resp := buildNXDOMAINPacket(pkt, d.scratch[:]); len(resp) > 0 {
				_ = d.inner.WritePacket(resp)
				continue
			}
		}
		return n, nil
	}
}

func (d *filteringTunnelDevice) WritePacket(pkt []byte) error {
	return d.inner.WritePacket(pkt)
}

// parseDNSQueryName extracts the QNAME from an IPv4 or IPv6 UDP/53 DNS query.
func parseDNSQueryName(pkt []byte) (string, bool) {
	if len(pkt) < 28 {
		return "", false
	}
	ipHdrLen, ok := udpDNSPayloadOffset(pkt)
	if !ok {
		return "", false
	}
	dns := pkt[ipHdrLen+8:]
	if len(dns) < 12 {
		return "", false
	}
	flags := binary.BigEndian.Uint16(dns[2:4])
	if flags&0x8000 != 0 { // QR must be 0 (query)
		return "", false
	}
	qdCount := binary.BigEndian.Uint16(dns[4:6])
	if qdCount < 1 {
		return "", false
	}
	qname, _, ok := decodeDNSQName(dns, 12)
	return qname, ok
}

// udpDNSPayloadOffset returns the IP header length if pkt is an unfragmented
// IPv4 or IPv6 UDP packet destined for port 53.
func udpDNSPayloadOffset(pkt []byte) (int, bool) {
	if len(pkt) < 1 {
		return 0, false
	}
	version := pkt[0] >> 4
	switch version {
	case 4:
		if len(pkt) < 28 {
			return 0, false
		}
		ihl := int(pkt[0]&0x0f) * 4
		if ihl < 20 || len(pkt) < ihl+8 {
			return 0, false
		}
		if pkt[9] != 17 { // UDP
			return 0, false
		}
		frag := binary.BigEndian.Uint16(pkt[6:8])
		if frag&0x1fff != 0 || frag&0x2000 != 0 { // fragmented
			return 0, false
		}
		totalLen := int(binary.BigEndian.Uint16(pkt[2:4]))
		if totalLen > len(pkt) || totalLen < ihl+8 {
			return 0, false
		}
		dstPort := binary.BigEndian.Uint16(pkt[ihl+2 : ihl+4])
		if dstPort != 53 {
			return 0, false
		}
		return ihl, true
	case 6:
		if len(pkt) < 48 {
			return 0, false
		}
		if pkt[6] != 17 { // Next Header UDP (no extension headers)
			return 0, false
		}
		payloadLen := int(binary.BigEndian.Uint16(pkt[4:6]))
		if payloadLen < 8 || 40+payloadLen > len(pkt) {
			return 0, false
		}
		dstPort := binary.BigEndian.Uint16(pkt[42:44])
		if dstPort != 53 {
			return 0, false
		}
		return 40, true
	default:
		return 0, false
	}
}

// decodeDNSQName decodes an uncompressed DNS QNAME safely with strict bounds checks.
func decodeDNSQName(dns []byte, offset int) (string, int, bool) {
	var b strings.Builder
	pos := offset
	totalLen := 0
	for {
		if pos >= len(dns) {
			return "", 0, false
		}
		labelLen := int(dns[pos])
		if labelLen == 0 {
			if totalLen == 0 {
				return "", 0, false
			}
			return b.String(), pos + 1, true
		}
		if labelLen&0xC0 != 0 || labelLen > 63 {
			return "", 0, false
		}
		pos++
		if pos+labelLen > len(dns) {
			return "", 0, false
		}
		totalLen += labelLen + 1
		if totalLen > 255 {
			return "", 0, false
		}
		if b.Len() > 0 {
			b.WriteByte('.')
		}
		for i := 0; i < labelLen; i++ {
			c := dns[pos+i]
			if c >= 'A' && c <= 'Z' {
				c += 'a' - 'A'
			}
			b.WriteByte(c)
		}
		pos += labelLen
	}
}

// buildNXDOMAINPacket constructs a valid IPv4/IPv6 UDP DNS NXDOMAIN reply
// mirroring the query packet's question section.
func buildNXDOMAINPacket(queryPkt []byte, out []byte) []byte {
	ipHdrLen, ok := udpDNSPayloadOffset(queryPkt)
	if !ok {
		return nil
	}
	udpHdr := queryPkt[ipHdrLen : ipHdrLen+8]
	dnsQuery := queryPkt[ipHdrLen+8:]
	if len(dnsQuery) < 12 {
		return nil
	}
	_, qnameEnd, ok := decodeDNSQName(dnsQuery, 12)
	if !ok || qnameEnd+4 > len(dnsQuery) {
		return nil
	}
	questionEnd := qnameEnd + 4
	dnsRespLen := questionEnd
	version := queryPkt[0] >> 4
	respIPHdrLen := 20
	if version == 6 {
		respIPHdrLen = 40
	}
	totalLen := respIPHdrLen + 8 + dnsRespLen
	if totalLen > len(out) {
		out = make([]byte, totalLen)
	}
	resp := out[:totalLen]
	clear(resp)

	udpLen := 8 + dnsRespLen
	// Copy DNS response header + question.
	dnsResp := resp[respIPHdrLen+8:]
	copy(dnsResp, dnsQuery[:questionEnd])
	// Preserve ID (bytes 0..1) and RD bit (0x0100), set QR=1, RA=1, RCODE=3 (NXDOMAIN).
	reqFlags := binary.BigEndian.Uint16(dnsQuery[2:4])
	respFlags := uint16(0x8000) | (reqFlags & 0x0100) | 0x0080 | 0x0003
	binary.BigEndian.PutUint16(dnsResp[2:4], respFlags)
	binary.BigEndian.PutUint16(dnsResp[4:6], 1) // QDCOUNT=1
	binary.BigEndian.PutUint16(dnsResp[6:8], 0) // ANCOUNT=0
	binary.BigEndian.PutUint16(dnsResp[8:10], 0)
	binary.BigEndian.PutUint16(dnsResp[10:12], 0)

	// UDP header (swap src/dst ports).
	respUDP := resp[respIPHdrLen : respIPHdrLen+8]
	copy(respUDP[0:2], udpHdr[2:4]) // src port = 53
	copy(respUDP[2:4], udpHdr[0:2]) // dst port = client port
	binary.BigEndian.PutUint16(respUDP[4:6], uint16(udpLen))
	binary.BigEndian.PutUint16(respUDP[6:8], 0)

	if version == 4 {
		resp[0] = 0x45
		binary.BigEndian.PutUint16(resp[2:4], uint16(totalLen))
		resp[8] = 64 // TTL
		resp[9] = 17 // UDP
		copy(resp[12:16], queryPkt[16:20])
		copy(resp[16:20], queryPkt[12:16])
		binary.BigEndian.PutUint16(resp[10:12], ipv4HeaderChecksum(resp[:20]))
		udpCsum := udpChecksumIPv4(resp[12:16], resp[16:20], resp[20:totalLen])
		binary.BigEndian.PutUint16(respUDP[6:8], udpCsum)
	} else {
		resp[0] = 0x60
		binary.BigEndian.PutUint16(resp[4:6], uint16(udpLen))
		resp[6] = 17 // UDP
		resp[7] = 64 // Hop Limit
		copy(resp[8:24], queryPkt[24:40])
		copy(resp[24:40], queryPkt[8:24])
		udpCsum := udpChecksumIPv6(resp[8:24], resp[24:40], resp[40:totalLen])
		binary.BigEndian.PutUint16(respUDP[6:8], udpCsum)
	}

	return resp
}

func ipv4HeaderChecksum(hdr []byte) uint16 {
	var sum uint32
	for i := 0; i+1 < len(hdr); i += 2 {
		sum += uint32(binary.BigEndian.Uint16(hdr[i : i+2]))
	}
	for sum>>16 != 0 {
		sum = (sum & 0xffff) + (sum >> 16)
	}
	return ^uint16(sum)
}

func udpChecksumIPv4(src, dst, udpPkt []byte) uint16 {
	var sum uint32
	for i := 0; i < 4; i += 2 {
		sum += uint32(binary.BigEndian.Uint16(src[i : i+2]))
		sum += uint32(binary.BigEndian.Uint16(dst[i : i+2]))
	}
	sum += 17
	sum += uint32(len(udpPkt))
	sum = addOnesComplementBytes(sum, udpPkt)
	csum := finalizeOnesComplement(sum)
	if csum == 0 {
		return 0xffff
	}
	return csum
}

func udpChecksumIPv6(src, dst, udpPkt []byte) uint16 {
	var sum uint32
	for i := 0; i < 16; i += 2 {
		sum += uint32(binary.BigEndian.Uint16(src[i : i+2]))
		sum += uint32(binary.BigEndian.Uint16(dst[i : i+2]))
	}
	sum += uint32(len(udpPkt))
	sum += 17
	sum = addOnesComplementBytes(sum, udpPkt)
	csum := finalizeOnesComplement(sum)
	if csum == 0 {
		return 0xffff
	}
	return csum
}

func addOnesComplementBytes(sum uint32, data []byte) uint32 {
	i := 0
	for ; i+1 < len(data); i += 2 {
		sum += uint32(binary.BigEndian.Uint16(data[i : i+2]))
	}
	if i < len(data) {
		sum += uint32(data[i]) << 8
	}
	return sum
}

func finalizeOnesComplement(sum uint32) uint16 {
	for sum>>16 != 0 {
		sum = (sum & 0xffff) + (sum >> 16)
	}
	return ^uint16(sum)
}

func parseIPv4OrDefault(raw string) ([4]byte, bool) {
	clean := strings.TrimSpace(raw)
	if idx := strings.IndexByte(clean, '/'); idx > 0 {
		clean = clean[:idx]
	}
	addr, err := netip.ParseAddr(clean)
	if err != nil || !addr.Is4() {
		return [4]byte{}, false
	}
	return addr.As4(), true
}
