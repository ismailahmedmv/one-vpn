package onevpncore

import (
	"encoding/binary"
	"net/netip"
	"testing"
)

type stubTunnelDevice struct {
	reads  [][]byte
	writes [][]byte
	idx    int
}

func (s *stubTunnelDevice) ReadPacket(buf []byte) (int, error) {
	if s.idx >= len(s.reads) {
		return 0, nil
	}
	n := copy(buf, s.reads[s.idx])
	s.idx++
	return n, nil
}

func (s *stubTunnelDevice) WritePacket(pkt []byte) error {
	cp := make([]byte, len(pkt))
	copy(cp, pkt)
	s.writes = append(s.writes, cp)
	return nil
}

func buildDNSQueryPayload(id uint16, name string) []byte {
	var pkt []byte
	hdr := make([]byte, 12)
	binary.BigEndian.PutUint16(hdr[0:2], id)
	binary.BigEndian.PutUint16(hdr[2:4], 0x0100) // RD=1
	binary.BigEndian.PutUint16(hdr[4:6], 1)      // QDCOUNT=1
	pkt = append(pkt, hdr...)
	for _, label := range splitDot(name) {
		pkt = append(pkt, byte(len(label)))
		pkt = append(pkt, []byte(label)...)
	}
	pkt = append(pkt, 0x00, 0x00, 0x01, 0x00, 0x01) // QTYPE=A, QCLASS=IN
	return pkt
}

func splitDot(s string) []string {
	var out []string
	start := 0
	for i := 0; i <= len(s); i++ {
		if i == len(s) || s[i] == '.' {
			if i > start {
				out = append(out, s[start:i])
			}
			start = i + 1
		}
	}
	return out
}

func buildIPv4UDPDNSQuery(srcIP, dstIP string, srcPort uint16, id uint16, name string) []byte {
	dns := buildDNSQueryPayload(id, name)
	udpLen := 8 + len(dns)
	totalLen := 20 + udpLen
	pkt := make([]byte, totalLen)
	pkt[0] = 0x45
	binary.BigEndian.PutUint16(pkt[2:4], uint16(totalLen))
	pkt[8] = 64
	pkt[9] = 17
	s := netip.MustParseAddr(srcIP).As4()
	d := netip.MustParseAddr(dstIP).As4()
	copy(pkt[12:16], s[:])
	copy(pkt[16:20], d[:])
	binary.BigEndian.PutUint16(pkt[10:12], ipv4HeaderChecksum(pkt[:20]))
	binary.BigEndian.PutUint16(pkt[20:22], srcPort)
	binary.BigEndian.PutUint16(pkt[22:24], 53)
	binary.BigEndian.PutUint16(pkt[24:26], uint16(udpLen))
	copy(pkt[28:], dns)
	return pkt
}

func buildIPv6UDPDNSQuery(srcIP, dstIP string, srcPort uint16, id uint16, name string) []byte {
	dns := buildDNSQueryPayload(id, name)
	udpLen := 8 + len(dns)
	pkt := make([]byte, 40+udpLen)
	pkt[0] = 0x60
	binary.BigEndian.PutUint16(pkt[4:6], uint16(udpLen))
	pkt[6] = 17
	pkt[7] = 64
	s := netip.MustParseAddr(srcIP).As16()
	d := netip.MustParseAddr(dstIP).As16()
	copy(pkt[8:24], s[:])
	copy(pkt[24:40], d[:])
	binary.BigEndian.PutUint16(pkt[40:42], srcPort)
	binary.BigEndian.PutUint16(pkt[42:44], 53)
	binary.BigEndian.PutUint16(pkt[44:46], uint16(udpLen))
	copy(pkt[48:], dns)
	return pkt
}

func TestShouldBlockDomain(t *testing.T) {
	if !shouldBlockDomain("ads.doubleclick.net", true, false) {
		t.Fatal("expected ads.doubleclick.net to be blocked when blockAds=true")
	}
	if shouldBlockDomain("ads.doubleclick.net", false, false) {
		t.Fatal("expected ads.doubleclick.net to pass when blockAds=false")
	}
	if shouldBlockDomain("example.com", true, true) {
		t.Fatal("expected example.com to pass")
	}
}

func TestFilteringTunnelDeviceIPv4AndIPv6(t *testing.T) {
	blockedV4 := buildIPv4UDPDNSQuery("172.16.0.2", "1.1.1.1", 51234, 0x1234, "stats.g.doubleclick.net")
	blockedV6 := buildIPv6UDPDNSQuery("fd00::2", "2606:4700:4700::1111", 52222, 0x4321, "google-analytics.com")
	allowedV4 := buildIPv4UDPDNSQuery("172.16.0.2", "1.1.1.1", 53333, 0x9999, "example.com")

	inner := &stubTunnelDevice{reads: [][]byte{blockedV4, blockedV6, allowedV4}}
	flt := newFilteringTunnelDevice(inner, true, true)

	buf := make([]byte, 1500)
	n, err := flt.ReadPacket(buf)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if n != len(allowedV4) {
		t.Fatalf("expected allowed packet len %d, got %d", len(allowedV4), n)
	}
	if len(inner.writes) != 2 {
		t.Fatalf("expected 2 NXDOMAIN replies, got %d", len(inner.writes))
	}

	// Verify IPv4 NXDOMAIN header checksum & flags.
	r4 := inner.writes[0]
	if r4[0]>>4 != 4 || ipv4HeaderChecksum(r4[:20]) != 0 {
		t.Fatal("invalid IPv4 header checksum in NXDOMAIN reply")
	}
	if binary.BigEndian.Uint16(r4[20:22]) != 53 || binary.BigEndian.Uint16(r4[22:24]) != 51234 {
		t.Fatal("unexpected swapped UDP ports in IPv4 NXDOMAIN reply")
	}
	flags4 := binary.BigEndian.Uint16(r4[30:32])
	if flags4&0x8000 == 0 || flags4&0x000f != 3 {
		t.Fatalf("expected QR=1 and RCODE=3, got flags 0x%x", flags4)
	}
	if udpChecksumIPv4(r4[12:16], r4[16:20], r4[20:]) != 0xffff {
		t.Fatal("invalid IPv4 UDP checksum in NXDOMAIN reply")
	}

	// Verify IPv6 NXDOMAIN flags & UDP checksum.
	r6 := inner.writes[1]
	if r6[0]>>4 != 6 {
		t.Fatal("expected IPv6 NXDOMAIN reply")
	}
	flags6 := binary.BigEndian.Uint16(r6[50:52])
	if flags6&0x8000 == 0 || flags6&0x000f != 3 {
		t.Fatalf("expected IPv6 QR=1 and RCODE=3, got flags 0x%x", flags6)
	}
	if udpChecksumIPv6(r6[8:24], r6[24:40], r6[40:]) != 0xffff {
		t.Fatal("invalid IPv6 UDP checksum in NXDOMAIN reply")
	}
}
