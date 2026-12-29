package daemon

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/engines"
)

const (
	helperEngineEnv        = "ONEVPN_TEST_HELPER_ENGINE"
	helperRegisterFailsEnv = "ONEVPN_TEST_HELPER_REGISTER_FAILS"
)

// TestMain lets the test binary double as a tunnel engine, so these tests run
// the real ProcessAdapter against a real process on every platform.
func TestMain(m *testing.M) {
	if os.Getenv(helperEngineEnv) == "1" {
		runHelperEngine(os.Args[1:])
		return
	}
	os.Exit(m.Run())
}

// runHelperEngine is a SOCKS5 server that never contacts the requested target.
// It answers "via-tunnel <pid> <target>", then echoes. A target that receives a
// connection was therefore reached outside the tunnel.
func runHelperEngine(args []string) {
	if len(args) > 0 && args[0] == "register" {
		os.Exit(runHelperRegister(args))
	}
	port := ""
	for i, a := range args {
		if a == "-p" && i+1 < len(args) {
			port = args[i+1]
		}
	}
	ln, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", port))
	if err != nil {
		os.Exit(1)
	}
	for {
		c, err := ln.Accept()
		if err != nil {
			os.Exit(1)
		}
		go func() {
			defer c.Close()
			head := make([]byte, 7) // greeting (3), then request header (4)
			if _, err := io.ReadFull(c, head[:3]); err != nil {
				return
			}
			_, _ = c.Write([]byte{0x05, 0x00})
			if _, err := io.ReadFull(c, head[3:]); err != nil {
				return
			}
			var size int
			switch head[6] {
			case 0x01:
				size = 4
			case 0x04:
				size = 16
			case 0x03:
				n := make([]byte, 1)
				if _, err := io.ReadFull(c, n); err != nil {
					return
				}
				size = int(n[0])
			}
			addr := make([]byte, size+2)
			if _, err := io.ReadFull(c, addr); err != nil {
				return
			}
			host := string(addr[:size])
			if head[6] != 0x03 {
				host = net.IP(addr[:size]).String()
			}
			target := net.JoinHostPort(host, strconv.Itoa(int(binary.BigEndian.Uint16(addr[size:]))))
			_, _ = c.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
			_, _ = fmt.Fprintf(c, "via-tunnel %d %s\n", os.Getpid(), target)
			_, _ = io.Copy(c, c)
		}()
	}
}

// runHelperRegister behaves like "usque register", without contacting Cloudflare.
func runHelperRegister(args []string) int {
	if os.Getenv(helperRegisterFailsEnv) == "1" {
		fmt.Fprintln(os.Stderr, "Failed to register: made-up reason")
		return 1
	}
	accepted, path := false, ""
	for i, a := range args {
		if a == "--accept-tos" {
			accepted = true
		}
		if a == "-c" && i+1 < len(args) {
			path = args[i+1]
		}
	}
	if !accepted {
		return 1
	}
	saved := `{"private_key":"` + testSecret + `","endpoint_pub_key":"made-up","ipv4":"172.16.0.2"}`
	if os.WriteFile(path, []byte(saved), 0o600) != nil {
		return 1
	}
	return 0
}

func newHelperEngineDaemon(t *testing.T, killSwitch bool) *Daemon {
	t.Helper()
	d := newUnregisteredEngineDaemon(t, killSwitch)
	if err := d.AcceptCloudflareTerms(CloudflareTermsVersion); err != nil {
		t.Fatal(err)
	}
	return d
}

// newUnregisteredEngineDaemon is a fresh install: no registration and no accepted terms.
func newUnregisteredEngineDaemon(t *testing.T, killSwitch bool) *Daemon {
	t.Helper()
	t.Setenv(helperEngineEnv, "1")
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	adapter, err := engines.NewProcessAdapter(engines.EngineSpec{
		Name:      "usque",
		License:   "MIT",
		Protocols: []config.Protocol{config.ProtocolMASQUE},
	}, exe)
	if err != nil {
		t.Fatal(err)
	}
	d := newDaemonWithAdapter(t, adapter, killSwitch)
	d.opts.StateDir = t.TempDir()
	startTestDaemon(t, d)
	return d
}

// openTunnel sends CONNECT through the proxy and returns the open connection.
func openTunnel(t *testing.T, d *Daemon, target string) (net.Conn, *bufio.Reader) {
	t.Helper()
	conn := dialTestProxy(t, d.ProxyAddr())
	t.Cleanup(func() { _ = conn.Close() })
	if _, err := io.WriteString(conn, "CONNECT "+target+" HTTP/1.1\r\nHost: "+target+"\r\n\r\n"); err != nil {
		t.Fatal(err)
	}
	br := bufio.NewReader(conn)
	resp, err := http.ReadResponse(br, &http.Request{Method: http.MethodConnect})
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("CONNECT %s: got %d", target, resp.StatusCode)
	}
	return conn, br
}

func enginePID(t *testing.T, br *bufio.Reader, wantTarget string) int {
	t.Helper()
	line, err := br.ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	fields := strings.Fields(line)
	if len(fields) != 3 || fields[0] != "via-tunnel" || fields[2] != wantTarget {
		t.Fatalf("LEAK: expected %s through the tunnel, got %q", wantTarget, line)
	}
	pid, err := strconv.Atoi(fields[1])
	if err != nil {
		t.Fatal(err)
	}
	return pid
}

func TestLeakTunnelCarriesTrafficAndHostnames(t *testing.T) {
	for _, mode := range []config.MasterMode{config.ModeSpeed, config.ModeMask} {
		t.Run(string(mode), func(t *testing.T) {
			d := newHelperEngineDaemon(t, true)
			if _, err := d.SetMode(context.Background(), mode); err != nil {
				t.Fatal(err)
			}
			target, assertUntouched := newUntouchedTarget(t)
			_, br := openTunnel(t, d, target)
			enginePID(t, br, target)
			assertUntouched()

			// The engine must get the name itself. Resolving it here would leak DNS.
			name := "dns-leak-check.invalid:443"
			_, br = openTunnel(t, d, name)
			enginePID(t, br, name)
		})
	}
}

func TestKillSwitchBlocksWhenEngineCrashes(t *testing.T) {
	for _, killSwitch := range []bool{true, false} {
		t.Run(fmt.Sprintf("kill switch %v", killSwitch), func(t *testing.T) {
			d := newHelperEngineDaemon(t, killSwitch)
			if _, err := d.SetMode(context.Background(), config.ModeSpeed); err != nil {
				t.Fatal(err)
			}
			target, assertUntouched := newUntouchedTarget(t)
			conn, br := openTunnel(t, d, target)
			proc, err := os.FindProcess(enginePID(t, br, target))
			if err != nil {
				t.Fatal(err)
			}
			if err := proc.Kill(); err != nil {
				t.Fatal(err)
			}

			if _, err := br.ReadByte(); err == nil {
				t.Fatal("expected the open connection to end with the engine")
			}
			_ = conn.Close()
			deadline := time.Now().Add(5 * time.Second)
			for d.Status().Connected {
				if time.Now().After(deadline) {
					t.Fatal("status still reports connected after the engine died")
				}
				time.Sleep(10 * time.Millisecond)
			}
			if code := httpProxyStatus(t, d.ProxyAddr(), http.MethodConnect, target); code != http.StatusBadGateway {
				t.Fatalf("HTTP: expected 502, got %d", code)
			}
			if rep := socks5ReplyCode(t, d.ProxyAddr(), target); rep != 0x05 {
				t.Fatalf("SOCKS5: expected reply 0x05, got 0x%02x", rep)
			}
			assertUntouched()

			if _, err := d.SetMode(context.Background(), config.ModeSpeed); err != nil {
				t.Fatalf("reconnect: %v", err)
			}
			_, br = openTunnel(t, d, target)
			enginePID(t, br, target)
			assertUntouched()
		})
	}
}

// newEchoTarget accepts connections and echoes, standing in for a website.
func newEchoTarget(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				_, _ = io.Copy(c, c)
			}()
		}
	}()
	return ln.Addr().String()
}

func echoes(conn net.Conn, br *bufio.Reader) bool {
	if _, err := io.WriteString(conn, "x"); err != nil {
		return false
	}
	b, err := br.ReadByte()
	return err == nil && b == 'x'
}

func TestLeakOpenDirectConnectionsCloseWhenProtectionStarts(t *testing.T) {
	on := true
	cases := []struct {
		name   string
		from   config.MasterMode
		bypass bool
		start  func(*Daemon) error
	}{
		{"off to speed", config.ModeOff, false, func(d *Daemon) error {
			_, err := d.SetMode(context.Background(), config.ModeSpeed)
			return err
		}},
		{"dns to mask", config.ModeDNS, false, func(d *Daemon) error {
			_, err := d.SetMode(context.Background(), config.ModeMask)
			return err
		}},
		{"kill switch on", config.ModeDNS, false, func(d *Daemon) error {
			_, err := d.UpdateSettings(context.Background(), SettingsPatch{KillSwitch: &on})
			return err
		}},
		{"bypass rule keeps its connection", config.ModeOff, true, func(d *Daemon) error {
			_, err := d.SetMode(context.Background(), config.ModeSpeed)
			return err
		}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			d := newDaemonWithAdapter(t, &fakeTunnelAdapter{}, false)
			startTestDaemon(t, d)
			if tc.bypass {
				if _, err := d.UpdateSettings(context.Background(), SettingsPatch{LANBypass: &on}); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := d.SetMode(context.Background(), tc.from); err != nil {
				t.Fatal(err)
			}
			conn, br := openTunnel(t, d, newEchoTarget(t))
			if !echoes(conn, br) {
				t.Fatal("direct connection should work before protection starts")
			}
			if err := tc.start(d); err != nil {
				t.Fatal(err)
			}
			if got := echoes(conn, br); got != tc.bypass {
				t.Fatalf("connection open after protection started: got %v, want %v", got, tc.bypass)
			}
		})
	}
}

func TestLeakDirectDialRacingWithConnectIsDropped(t *testing.T) {
	d := newDaemonWithAdapter(t, &fakeTunnelAdapter{}, false)
	target := newEchoTarget(t)
	dialing, release := make(chan struct{}), make(chan struct{})
	d.directDialer = &net.Dialer{Control: func(string, string, syscall.RawConn) error {
		close(dialing)
		<-release
		return nil
	}}

	result := make(chan error, 1)
	go func() {
		conn, err := d.dialTarget(context.Background(), target, false)
		if conn != nil {
			_ = conn.Close()
		}
		result <- err
	}()
	<-dialing
	if _, err := d.SetMode(context.Background(), config.ModeSpeed); err != nil {
		t.Fatal(err)
	}
	close(release)
	if err := <-result; !errors.Is(err, errNoTunnel) {
		t.Fatalf("expected errNoTunnel for a dial that raced with connect, got %v", err)
	}
}
