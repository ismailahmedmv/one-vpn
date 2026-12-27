package engines

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

func startMockSOCKS5Server(t *testing.T, rejectCode byte) (string, <-chan string) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen mock socks5: %v", err)
	}
	t.Cleanup(func() { _ = ln.Close() })

	targets := make(chan string, 8)
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				var greet [3]byte
				if _, err := io.ReadFull(c, greet[:]); err != nil {
					return
				}
				if greet[0] != 0x05 {
					return
				}
				_, _ = c.Write([]byte{0x05, 0x00})

				var hdr [4]byte
				if _, err := io.ReadFull(c, hdr[:]); err != nil {
					return
				}
				var host string
				switch hdr[3] {
				case socks5AtypIPv4:
					var ip [4]byte
					if _, err := io.ReadFull(c, ip[:]); err != nil {
						return
					}
					host = net.IP(ip[:]).String()
				case socks5AtypIPv6:
					var ip [16]byte
					if _, err := io.ReadFull(c, ip[:]); err != nil {
						return
					}
					host = net.IP(ip[:]).String()
				case socks5AtypDomain:
					var n [1]byte
					if _, err := io.ReadFull(c, n[:]); err != nil {
						return
					}
					buf := make([]byte, n[0])
					if _, err := io.ReadFull(c, buf); err != nil {
						return
					}
					host = string(buf)
				default:
					return
				}
				var portBuf [2]byte
				if _, err := io.ReadFull(c, portBuf[:]); err != nil {
					return
				}
				port := binary.BigEndian.Uint16(portBuf[:])
				select {
				case targets <- net.JoinHostPort(host, itoa(int(port))):
				default:
				}

				if rejectCode != 0 {
					_, _ = c.Write([]byte{0x05, rejectCode, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
					return
				}
				_, _ = c.Write([]byte{0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0})
				_, _ = io.Copy(c, c)
			}(conn)
		}
	}()
	return ln.Addr().String(), targets
}

func itoa(v int) string {
	if v == 0 {
		return "0"
	}
	var buf [12]byte
	i := len(buf)
	for v > 0 {
		i--
		buf[i] = byte('0' + v%10)
		v /= 10
	}
	return string(buf[i:])
}

func TestDialSOCKS5AddressTypesAndEcho(t *testing.T) {
	proxyAddr, targets := startMockSOCKS5Server(t, 0)
	cases := []string{
		"example.com:443",
		"198.51.100.10:8443",
		"[2001:db8::1]:443",
	}

	for _, target := range cases {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		conn, err := DialSOCKS5(ctx, proxyAddr, target)
		cancel()
		if err != nil {
			t.Fatalf("DialSOCKS5(%q) failed: %v", target, err)
		}
		gotTarget := <-targets
		if gotTarget != target {
			_ = conn.Close()
			t.Fatalf("mock saw target %q, want %q", gotTarget, target)
		}
		payload := []byte("one-vpn-socks5-echo-" + target)
		if _, err := conn.Write(payload); err != nil {
			_ = conn.Close()
			t.Fatalf("write echo: %v", err)
		}
		reply := make([]byte, len(payload))
		if _, err := io.ReadFull(conn, reply); err != nil {
			_ = conn.Close()
			t.Fatalf("read echo: %v", err)
		}
		_ = conn.Close()
		if !bytes.Equal(reply, payload) {
			t.Fatalf("echo mismatch: got %q want %q", reply, payload)
		}
	}
}

func TestDialSOCKS5Rejection(t *testing.T) {
	proxyAddr, _ := startMockSOCKS5Server(t, 0x05)
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()

	_, err := DialSOCKS5(ctx, proxyAddr, "example.com:443")
	if err == nil || !strings.Contains(err.Error(), "0x05") {
		t.Fatalf("expected SOCKS5 rejection code error, got: %v", err)
	}
}

func TestProcessAdapterRejectsMissingBinaryAndGPL(t *testing.T) {
	badSpec := EngineSpec{
		Name:      "disallowed",
		License:   "GPL-3.0",
		Protocols: []config.Protocol{config.ProtocolWireGuard},
	}
	if _, err := NewProcessAdapter(badSpec, "/nonexistent/bin"); err == nil {
		t.Fatal("expected GPL adapter license to be rejected")
	}

	okSpec := EngineSpec{
		Name:       "usque",
		BinaryName: "usque",
		License:    "MIT",
		Protocols:  []config.Protocol{config.ProtocolMASQUE},
	}
	adapter, err := NewProcessAdapter(okSpec, "/nonexistent/onevpn-missing-usque")
	if err != nil {
		t.Fatalf("unexpected error constructing MIT adapter: %v", err)
	}
	if adapter.Info().Available {
		t.Fatal("expected missing binary to report Available=false")
	}
	if _, err := adapter.Start(context.Background(), config.Default(), config.ProtocolMASQUE); err == nil {
		t.Fatal("expected Start to fail for missing binary")
	}
}

func TestLeakBuildDefaultRegistryHasOnlyRealEngines(t *testing.T) {
	// Hide engines installed on the host.
	t.Setenv("PATH", t.TempDir())

	reg, infos := BuildDefaultRegistry(t.TempDir())
	if len(infos) != 0 {
		t.Fatalf("expected an empty registry without engines, got %+v", infos)
	}
	for _, proto := range failover.FailoverOrder(config.ProfileFullMask) {
		if a := reg.Find(proto); a != nil {
			t.Fatalf("%s resolved to %q without any engine installed", proto, a.Info().Name)
		}
	}

	dir := t.TempDir()
	name := "usque"
	if runtime.GOOS == "windows" {
		name += ".exe"
	}
	if err := os.WriteFile(filepath.Join(dir, name), []byte("stub"), 0o755); err != nil {
		t.Fatal(err)
	}
	reg, infos = BuildDefaultRegistry(dir)
	if len(infos) != 1 || infos[0].Name != "usque" || infos[0].License != "MIT" {
		t.Fatalf("expected only usque, got %+v", infos)
	}
	if reg.Find(config.ProtocolMASQUE) == nil {
		t.Fatal("expected usque to serve MASQUE")
	}
	if reg.Find(config.ProtocolWireGuard) != nil {
		t.Fatal("expected no adapter for WireGuard")
	}
}
