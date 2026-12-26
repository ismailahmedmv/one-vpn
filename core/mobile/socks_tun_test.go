package onevpncore

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"testing"
	"time"
)

func TestDialSOCKS5MockServer(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer ln.Close()

	gotTarget := make(chan string, 1)
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()

		var greet [3]byte
		if _, err := io.ReadFull(conn, greet[:]); err != nil {
			return
		}
		_, _ = conn.Write([]byte{0x05, 0x00})

		var head [4]byte
		if _, err := io.ReadFull(conn, head[:]); err != nil {
			return
		}
		var host string
		switch head[3] {
		case 0x03:
			var l [1]byte
			_, _ = io.ReadFull(conn, l[:])
			b := make([]byte, l[0])
			_, _ = io.ReadFull(conn, b)
			host = string(b)
		case 0x01:
			var ip [4]byte
			_, _ = io.ReadFull(conn, ip[:])
			host = net.IP(ip[:]).String()
		}
		var p [2]byte
		_, _ = io.ReadFull(conn, p[:])
		gotTarget <- net.JoinHostPort(host, "443")

		_, _ = conn.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		_, _ = io.Copy(conn, conn)
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	conn, err := dialSOCKS5(ctx, ln.Addr().String(), "example.org:443")
	if err != nil {
		t.Fatalf("dialSOCKS5: %v", err)
	}
	defer conn.Close()

	if target := <-gotTarget; target != "example.org:443" {
		t.Fatalf("got target %q, want example.org:443", target)
	}
	msg := []byte("ping-tor")
	if _, err := conn.Write(msg); err != nil {
		t.Fatalf("Write: %v", err)
	}
	echo := make([]byte, len(msg))
	if _, err := io.ReadFull(conn, echo); err != nil {
		t.Fatalf("ReadFull: %v", err)
	}
	if !bytes.Equal(echo, msg) {
		t.Fatalf("echo mismatch: got %q want %q", echo, msg)
	}
}

func TestBuildUDPDNSResponseIPv4AndIPv6(t *testing.T) {
	dnsWire := []byte{
		0x12, 0x34, 0x81, 0x80, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x03, 'w', 'w', 'w', 0x00, 0x00, 0x01, 0x00, 0x01,
	}

	// Build minimal IPv4 UDP:53 query.
	q4 := make([]byte, 20+8+len(dnsWire))
	q4[0] = 0x45
	binary.BigEndian.PutUint16(q4[2:4], uint16(len(q4)))
	q4[9] = 17
	copy(q4[12:16], []byte{172, 16, 0, 2})
	copy(q4[16:20], []byte{1, 1, 1, 1})
	binary.BigEndian.PutUint16(q4[20:22], 51234)
	binary.BigEndian.PutUint16(q4[22:24], 53)
	binary.BigEndian.PutUint16(q4[24:26], uint16(8+len(dnsWire)))
	copy(q4[28:], dnsWire)

	r4 := buildUDPDNSResponse(q4, dnsWire)
	if len(r4) != len(q4) {
		t.Fatalf("IPv4 response length mismatch: got %d want %d", len(r4), len(q4))
	}
	if binary.BigEndian.Uint16(r4[20:22]) != 53 || binary.BigEndian.Uint16(r4[22:24]) != 51234 {
		t.Fatalf("IPv4 UDP ports not swapped")
	}
	if !bytes.Equal(r4[12:16], []byte{1, 1, 1, 1}) || !bytes.Equal(r4[16:20], []byte{172, 16, 0, 2}) {
		t.Fatalf("IPv4 addresses not swapped")
	}
	if ipv4HeaderChecksum(r4[:20]) != 0 {
		t.Fatalf("IPv4 header checksum invalid")
	}

	// Build minimal IPv6 UDP:53 query.
	q6 := make([]byte, 40+8+len(dnsWire))
	q6[0] = 0x60
	binary.BigEndian.PutUint16(q6[4:6], uint16(8+len(dnsWire)))
	q6[6] = 17
	copy(q6[8:24], net.ParseIP("fd00:1::2").To16())
	copy(q6[24:40], net.ParseIP("2606:4700:4700::1111").To16())
	binary.BigEndian.PutUint16(q6[40:42], 52345)
	binary.BigEndian.PutUint16(q6[42:44], 53)
	binary.BigEndian.PutUint16(q6[44:46], uint16(8+len(dnsWire)))
	copy(q6[48:], dnsWire)

	r6 := buildUDPDNSResponse(q6, dnsWire)
	if len(r6) != len(q6) {
		t.Fatalf("IPv6 response length mismatch: got %d want %d", len(r6), len(q6))
	}
	if binary.BigEndian.Uint16(r6[40:42]) != 53 || binary.BigEndian.Uint16(r6[42:44]) != 52345 {
		t.Fatalf("IPv6 UDP ports not swapped")
	}
	if !bytes.Equal(r6[8:24], q6[24:40]) || !bytes.Equal(r6[24:40], q6[8:24]) {
		t.Fatalf("IPv6 addresses not swapped")
	}
}

type blockingTestBridge struct {
	ch chan struct{}
}

func (b *blockingTestBridge) ReadPacket() ([]byte, error) {
	<-b.ch
	return nil, io.EOF
}

func (b *blockingTestBridge) WritePacket(_ []byte) error {
	return nil
}

func TestSocksTunnelLifecycle(t *testing.T) {
	br := &blockingTestBridge{ch: make(chan struct{})}
	tun, err := StartSocksTunBridgeEx("127.0.0.1:9050", br, true, true, 1280)
	if err != nil {
		t.Fatalf("StartSocksTunBridgeEx: %v", err)
	}
	if !tun.IsRunning() {
		t.Fatal("expected SocksTunnel running")
	}
	close(br.ch)
	tun.Stop()
	if tun.IsRunning() {
		t.Fatal("expected SocksTunnel stopped")
	}
}

func TestBuildDNSServfailAndCache(t *testing.T) {
	query := []byte{
		0xab, 0xcd, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x07, 'e', 'x', 'a', 'm', 'p', 'l', 'e', 0x03, 'c', 'o', 'm', 0x00, 0x00, 0x01, 0x00, 0x01,
	}
	sf := buildDNSServfail(query)
	if len(sf) < 12 {
		t.Fatalf("SERVFAIL too short: %d", len(sf))
	}
	if sf[0] != 0xab || sf[1] != 0xcd {
		t.Fatalf("SERVFAIL ID mismatch")
	}
	if sf[3]&0x0f != 2 {
		t.Fatalf("expected RCODE=2 (SERVFAIL), got %d", sf[3]&0x0f)
	}

	resolver := newSocksDNSResolver(nil)
	key, qEnd, ok := socksDNSQuestionKey(query)
	if !ok {
		t.Fatal("expected valid question key")
	}
	resp := append([]byte(nil), query...)
	resp[2] = 0x81
	resp[3] = 0x80
	resp[7] = 1
	// Answer: pointer to name (0xc00c), type A, class IN, TTL 120, rdlen 4, 93.184.216.34
	resp = append(resp, 0xc0, 0x0c, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x04, 93, 184, 216, 34)
	resolver.mu.Lock()
	resolver.storeLocked(key, resp)
	resolver.mu.Unlock()

	var got []byte
	resolver.handle(context.Background(), query, func(b []byte) { got = b })
	if len(got) != len(resp) || got[0] != 0xab || got[1] != 0xcd {
		t.Fatalf("expected cached DNS reply with matching ID")
	}
	if qEnd <= 12 {
		t.Fatalf("unexpected qEnd %d", qEnd)
	}
}

func TestBuildUDPPortUnreachableV4AndV6(t *testing.T) {
	// IPv4 UDP packet to 1.1.1.1:443 (QUIC)
	p4 := make([]byte, 20+8+4)
	p4[0] = 0x45
	binary.BigEndian.PutUint16(p4[2:4], uint16(len(p4)))
	p4[9] = 17
	copy(p4[12:16], []byte{10, 8, 0, 2})
	copy(p4[16:20], []byte{1, 1, 1, 1})
	binary.BigEndian.PutUint16(p4[20:22], 45000)
	binary.BigEndian.PutUint16(p4[22:24], 443)
	binary.BigEndian.PutUint16(p4[24:26], 12)

	icmp4, isUDP := buildUDPPortUnreachable(p4)
	if !isUDP || len(icmp4) < 28 {
		t.Fatalf("expected ICMPv4 unreachable reply, isUDP=%v len=%d", isUDP, len(icmp4))
	}
	if icmp4[9] != 1 || icmp4[20] != 3 || icmp4[21] != 3 {
		t.Fatalf("unexpected ICMPv4 header: proto=%d type=%d code=%d", icmp4[9], icmp4[20], icmp4[21])
	}
	if socksICMPChecksum(0, icmp4[:20]) != 0 || socksICMPChecksum(0, icmp4[20:]) != 0 {
		t.Fatalf("ICMPv4 checksum invalid")
	}

	// IPv6 UDP packet to 2606:4700:4700::1111:443 (QUIC)
	p6 := make([]byte, 40+8+4)
	p6[0] = 0x60
	binary.BigEndian.PutUint16(p6[4:6], 12)
	p6[6] = 17
	p6[7] = 64
	copy(p6[8:24], net.ParseIP("fd00:1::2").To16())
	copy(p6[24:40], net.ParseIP("2606:4700:4700::1111").To16())
	binary.BigEndian.PutUint16(p6[40:42], 45000)
	binary.BigEndian.PutUint16(p6[42:44], 443)
	binary.BigEndian.PutUint16(p6[44:46], 12)

	icmp6, isUDP6 := buildUDPPortUnreachable(p6)
	if !isUDP6 || len(icmp6) < 48 {
		t.Fatalf("expected ICMPv6 unreachable reply, isUDP=%v len=%d", isUDP6, len(icmp6))
	}
	if icmp6[6] != 58 || icmp6[40] != 1 || icmp6[41] != 4 {
		t.Fatalf("unexpected ICMPv6 header: next=%d type=%d code=%d", icmp6[6], icmp6[40], icmp6[41])
	}
}
