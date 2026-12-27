package onevpncore

import (
	"encoding/binary"
	"io"
	"net"
	"sync"
	"testing"
	"time"
)

// packetTestBridge plays the phone: tests push packets in and read replies out.
type packetTestBridge struct {
	in   chan []byte
	out  chan []byte
	once sync.Once
}

func (b *packetTestBridge) ReadPacket() ([]byte, error) {
	pkt, ok := <-b.in
	if !ok {
		return nil, io.EOF
	}
	return pkt, nil
}

func (b *packetTestBridge) WritePacket(pkt []byte) error {
	select {
	case b.out <- pkt:
	default:
	}
	return nil
}

// startLeakTestTunnel runs a SocksTunnel whose proxy records every requested
// target and then refuses it, as a tunnel that cannot reach the network would.
func startLeakTestTunnel(t *testing.T) (*packetTestBridge, <-chan string) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	targets := make(chan string, 64)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				buf := make([]byte, 22)
				if _, err := io.ReadFull(c, buf[:3]); err != nil {
					return
				}
				_, _ = c.Write([]byte{0x05, 0x00})
				if _, err := io.ReadFull(c, buf[:4]); err != nil {
					return
				}
				size := net.IPv4len
				if buf[3] == 0x04 {
					size = net.IPv6len
				}
				addr := buf[4 : 4+size+2]
				if _, err := io.ReadFull(c, addr); err != nil {
					return
				}
				targets <- (&net.TCPAddr{IP: addr[:size], Port: int(binary.BigEndian.Uint16(addr[size:]))}).String()
				_, _ = c.Write([]byte{0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
			}()
		}
	}()

	br := &packetTestBridge{in: make(chan []byte, 16), out: make(chan []byte, 64)}
	tun, err := StartSocksTunBridgeEx(ln.Addr().String(), br, false, false, 1280)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		br.once.Do(func() { close(br.in) })
		tun.Stop()
		_ = ln.Close()
	})
	return br, targets
}

func waitFor[T any](t *testing.T, ch <-chan T, what string) T {
	t.Helper()
	select {
	case v := <-ch:
		return v
	case <-time.After(10 * time.Second):
		t.Fatalf("timed out waiting for %s", what)
		panic("unreachable")
	}
}

func buildTCPSYN(src, dst string, srcPort, dstPort uint16) []byte {
	s, d := net.ParseIP(src), net.ParseIP(dst)
	tcp := make([]byte, 20)
	binary.BigEndian.PutUint16(tcp[0:], srcPort)
	binary.BigEndian.PutUint16(tcp[2:], dstPort)
	binary.BigEndian.PutUint32(tcp[4:], 1000)
	tcp[12], tcp[13] = 5<<4, 0x02
	binary.BigEndian.PutUint16(tcp[14:], 65535)

	var ip, pseudo []byte
	if s4, d4 := s.To4(), d.To4(); s4 != nil && d4 != nil {
		ip = make([]byte, 20)
		ip[0], ip[8], ip[9] = 0x45, 64, 6
		binary.BigEndian.PutUint16(ip[2:], uint16(len(ip)+len(tcp)))
		copy(ip[12:], s4)
		copy(ip[16:], d4)
		binary.BigEndian.PutUint16(ip[10:], ipv4HeaderChecksum(ip))
		pseudo = append(append([]byte{}, ip[12:20]...), 0, 6, 0, byte(len(tcp)))
	} else {
		ip = make([]byte, 40)
		ip[0], ip[6], ip[7] = 0x60, 6, 64
		binary.BigEndian.PutUint16(ip[4:], uint16(len(tcp)))
		copy(ip[8:], s.To16())
		copy(ip[24:], d.To16())
		pseudo = append(append([]byte{}, ip[8:40]...), 0, 0, 0, byte(len(tcp)), 0, 0, 0, 6)
	}
	sum := addOnesComplementBytes(addOnesComplementBytes(0, pseudo), tcp)
	binary.BigEndian.PutUint16(tcp[16:], finalizeOnesComplement(sum))
	return append(ip, tcp...)
}

func TestLeakTCPUsesOnlyTheProxyAndResetsWhenItFails(t *testing.T) {
	cases := []struct {
		name, src, dst, want string
		tcpFlags             int
	}{
		{"ipv4", "10.8.0.2", "203.0.113.9", "203.0.113.9:443", 20 + 13},
		{"ipv6", "fd00:1::2", "2001:db8::9", "[2001:db8::9]:443", 40 + 13},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			br, targets := startLeakTestTunnel(t)
			br.in <- buildTCPSYN(tc.src, tc.dst, 40000, 443)
			if got := waitFor(t, targets, "proxy request"); got != tc.want {
				t.Fatalf("proxy got %s, want %s", got, tc.want)
			}
			reply := waitFor(t, br.out, "reset")
			if len(reply) <= tc.tcpFlags || reply[tc.tcpFlags]&0x04 == 0 {
				t.Fatalf("expected a TCP reset, got % x", reply)
			}
		})
	}
}

func TestLeakDNSUsesOnlyTheProxyAndFailsClosed(t *testing.T) {
	doh := map[string]bool{"1.1.1.1:443": true, "9.9.9.9:443": true, "8.8.8.8:443": true}
	cases := []struct {
		name    string
		query   []byte
		dnsBase int
	}{
		{"ipv4", buildIPv4UDPDNSQuery("10.8.0.2", "192.0.2.53", 40001, 7, "dns-leak-check.example"), 28},
		{"ipv6", buildIPv6UDPDNSQuery("fd00:1::2", "2001:db8::53", 40001, 7, "dns-leak-check.example"), 48},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			br, targets := startLeakTestTunnel(t)
			br.in <- tc.query
			reply := waitFor(t, br.out, "DNS failure reply")
			if len(reply) < tc.dnsBase+12 || reply[tc.dnsBase+3]&0x0f != 2 {
				t.Fatalf("expected SERVFAIL, got % x", reply)
			}
			if len(targets) == 0 {
				t.Fatal("DNS lookup never reached the proxy")
			}
			for len(targets) > 0 {
				if got := <-targets; !doh[got] {
					t.Fatalf("LEAK: DNS lookup went to %s instead of encrypted DNS", got)
				}
			}
		})
	}
}

func TestLeakNonDNSUDPIsRejectedLocally(t *testing.T) {
	quic := buildIPv4UDPDNSQuery("10.8.0.2", "203.0.113.9", 40002, 7, "x.example")
	binary.BigEndian.PutUint16(quic[22:], 443)
	stun := buildIPv6UDPDNSQuery("fd00:1::2", "2001:db8::9", 40002, 7, "x.example")
	binary.BigEndian.PutUint16(stun[42:], 3478)

	cases := []struct {
		name       string
		pkt        []byte
		proto, typ int
		wantProto  byte
		wantType   byte
	}{
		{"ipv4 quic", quic, 9, 20, 1, 3},
		{"ipv6 webrtc", stun, 6, 40, 58, 1},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			br, targets := startLeakTestTunnel(t)
			br.in <- tc.pkt
			reply := waitFor(t, br.out, "ICMP unreachable")
			if len(reply) <= tc.typ || reply[tc.proto] != tc.wantProto || reply[tc.typ] != tc.wantType {
				t.Fatalf("expected ICMP unreachable, got % x", reply)
			}
			if len(targets) != 0 {
				t.Fatalf("UDP was forwarded to %s", <-targets)
			}
		})
	}
}
