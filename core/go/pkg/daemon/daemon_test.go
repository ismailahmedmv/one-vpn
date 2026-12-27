package daemon

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/routing"
)

func newTestDaemon(t *testing.T, serveUI bool) *Daemon {
	t.Helper()
	reg := failover.NewRegistry()
	if err := reg.Register(&fakeTunnelAdapter{passThrough: true}); err != nil {
		t.Fatal(err)
	}
	d, err := New(Options{
		ControlAddr: "127.0.0.1:0",
		ProxyAddr:   "127.0.0.1:0",
		ServeUI:     serveUI,
		Registry:    reg,
	})
	if err != nil {
		t.Fatalf("daemon.New failed: %v", err)
	}
	return d
}

func TestValidateLoopbackAddrRejectsNonLoopback(t *testing.T) {
	valid := []string{"127.0.0.1:10809", "127.0.0.1:0", "[::1]:10808", "localhost:10809"}
	for _, addr := range valid {
		if err := ValidateLoopbackAddr(addr); err != nil {
			t.Fatalf("expected loopback addr %q accepted, got %v", addr, err)
		}
	}

	invalid := []string{"0.0.0.0:10809", ":10809", "[::]:10808", "192.168.1.10:10809", "example.com:10809"}
	for _, addr := range invalid {
		if err := ValidateLoopbackAddr(addr); err == nil {
			t.Fatalf("expected non-loopback addr %q rejected", addr)
		}
	}
}

func TestControlAPIModesSettingsImportAndCORS(t *testing.T) {
	d := newTestDaemon(t, true)
	ts := httptest.NewServer(d.Handler())
	defer ts.Close()

	// 1. Verify default GET /api/status.
	resp, err := http.Get(ts.URL + "/api/status")
	if err != nil {
		t.Fatalf("GET /api/status failed: %v", err)
	}
	var status StatusResponse
	if err := json.NewDecoder(resp.Body).Decode(&status); err != nil {
		t.Fatalf("decode status failed: %v", err)
	}
	_ = resp.Body.Close()

	if status.Mode != config.ModeOff || status.Connected {
		t.Fatalf("expected initial mode off, got %+v", status)
	}
	if status.Settings.BlockAds || status.Settings.BlockTrackers {
		t.Fatal("expected ad/tracker blocking OFF by default")
	}

	// 2. Reject untrusted cross-site Origin and DNS-rebinding Host headers.
	rebindReq, _ := http.NewRequest(http.MethodGet, ts.URL+"/api/status", nil)
	rebindReq.Host = "rebind.evil.example:10809"
	rebindResp, err := http.DefaultClient.Do(rebindReq)
	if err != nil {
		t.Fatal(err)
	}
	_ = rebindResp.Body.Close()
	if rebindResp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for DNS rebinding Host header, got %d", rebindResp.StatusCode)
	}

	evilReq, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/mode", strings.NewReader(`{"mode":"mask"}`))
	evilReq.Header.Set("Origin", "https://evil.example")
	evilReq.Header.Set("Content-Type", "application/json")
	evilResp, err := http.DefaultClient.Do(evilReq)
	if err != nil {
		t.Fatal(err)
	}
	_ = evilResp.Body.Close()
	if evilResp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for untrusted Origin, got %d", evilResp.StatusCode)
	}

	// 3. Accept Chrome extension Origin for POST /api/mode -> mask.
	modeReq, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/mode", strings.NewReader(`{"mode":"mask"}`))
	modeReq.Header.Set("Origin", "chrome-extension://abcdefghijklmnop")
	modeReq.Header.Set("Content-Type", "application/json")
	modeResp, err := http.DefaultClient.Do(modeReq)
	if err != nil {
		t.Fatal(err)
	}
	if got := modeResp.Header.Get("Access-Control-Allow-Origin"); got != "chrome-extension://abcdefghijklmnop" {
		t.Fatalf("unexpected CORS header: %q", got)
	}
	var maskStatus StatusResponse
	if err := json.NewDecoder(modeResp.Body).Decode(&maskStatus); err != nil {
		t.Fatal(err)
	}
	_ = modeResp.Body.Close()

	if maskStatus.Mode != config.ModeMask || !maskStatus.Connected || !maskStatus.EffectiveTrafficPadding {
		t.Fatalf("expected Full Mask connected with auto Traffic Padding, got %+v", maskStatus)
	}
	if maskStatus.EffectiveMultiHop {
		t.Fatal("expected Multi-Hop false before enabled")
	}

	// 4. Enable Multi-Hop + BlockAds via POST /api/settings.
	settingsResp, err := http.Post(ts.URL+"/api/settings", "application/json", strings.NewReader(`{"multiHop":true,"blockAds":true}`))
	if err != nil {
		t.Fatal(err)
	}
	var updated StatusResponse
	if err := json.NewDecoder(settingsResp.Body).Decode(&updated); err != nil {
		t.Fatal(err)
	}
	_ = settingsResp.Body.Close()
	if !updated.EffectiveMultiHop || !updated.Settings.BlockAds || updated.Settings.BlockTrackers {
		t.Fatalf("unexpected settings update: %+v", updated)
	}

	// 5. Switch to Full Speed -> Multi-Hop and auto Traffic Padding turn off.
	speedResp, err := http.Post(ts.URL+"/api/mode", "application/json", strings.NewReader(`{"mode":"speed"}`))
	if err != nil {
		t.Fatal(err)
	}
	var speedStatus StatusResponse
	if err := json.NewDecoder(speedResp.Body).Decode(&speedStatus); err != nil {
		t.Fatal(err)
	}
	_ = speedResp.Body.Close()
	if speedStatus.EffectiveMultiHop || speedStatus.EffectiveTrafficPadding {
		t.Fatalf("expected Multi-Hop and auto Traffic Padding off in Full Speed: %+v", speedStatus)
	}

	// 6. Import a VLESS profile via POST /api/import and verify UUID is never returned.
	importPayload := `{"config":"vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&type=tcp#Edge-Test"}`
	importResp, err := http.Post(ts.URL+"/api/import", "application/json", strings.NewReader(importPayload))
	if err != nil {
		t.Fatal(err)
	}
	importBytes, err := io.ReadAll(importResp.Body)
	_ = importResp.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	if importResp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for valid import, got %d: %s", importResp.StatusCode, string(importBytes))
	}
	if strings.Contains(string(importBytes), "11111111-2222-3333-4444-555555555555") {
		t.Fatal("POST /api/import response leaked VLESS UUID")
	}

	// 7. Embedded desktop UI serves cleanly at /.
	uiResp, err := http.Get(ts.URL + "/")
	if err != nil {
		t.Fatal(err)
	}
	uiBody, _ := io.ReadAll(uiResp.Body)
	_ = uiResp.Body.Close()
	if uiResp.StatusCode != http.StatusOK || !strings.Contains(string(uiBody), "One VPN") {
		t.Fatalf("expected embedded UI HTML at /, got status %d", uiResp.StatusCode)
	}
}

func TestProxyHTTPConnectAndSOCKS5BlockingAndBypass(t *testing.T) {
	// Spin up an upstream echo/HTTP test server on loopback.
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "onevpn-upstream-ok")
	}))
	defer upstream.Close()

	// Custom rules: treat "ads.blocked.test" as ad domain and "bypass.local.test" as regional direct.
	rules := routing.NewRules(
		[]string{"bypass.local.test"},
		[]string{"ads.blocked.test"},
		[]string{"tracker.blocked.test"},
	)

	reg := failover.NewRegistry()
	if err := reg.Register(&fakeTunnelAdapter{passThrough: true}); err != nil {
		t.Fatal(err)
	}

	d, err := New(Options{
		ControlAddr: "127.0.0.1:0",
		ProxyAddr:   "127.0.0.1:0",
		InitialMode: config.ModeMask,
		Rules:       rules,
		Registry:    reg,
	})
	if err != nil {
		t.Fatal(err)
	}

	ctx, cancel := context.WithCancel(context.Background())
	if err := d.Start(ctx); err != nil {
		cancel()
		t.Fatalf("daemon.Start failed: %v", err)
	}
	t.Cleanup(func() {
		cancel()
		sCtx, sCancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer sCancel()
		_ = d.Shutdown(sCtx)
	})

	// Enable BlockAds and disable LANBypass for testing loopback upstream proxying.
	tTrue := true
	tFalse := false
	if _, err := d.UpdateSettings(context.Background(), SettingsPatch{
		BlockAds:  &tTrue,
		LANBypass: &tFalse,
	}); err != nil {
		t.Fatal(err)
	}

	proxyAddr := d.ProxyAddr()
	upstreamHostPort := strings.TrimPrefix(upstream.URL, "http://")

	// A. HTTP CONNECT to blocked ad domain -> 403 with X-OneVPN-Blocked header.
	conn, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = io.WriteString(conn, "CONNECT ads.blocked.test:443 HTTP/1.1\r\nHost: ads.blocked.test:443\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), &http.Request{Method: http.MethodConnect})
	_ = conn.Close()
	if err != nil {
		t.Fatalf("read blocked CONNECT response: %v", err)
	}
	if resp.StatusCode != http.StatusForbidden || resp.Header.Get("X-OneVPN-Blocked") != "dns-filter" {
		t.Fatalf("expected 403 dns-filter block, got %d (%v)", resp.StatusCode, resp.Header)
	}

	// B. HTTP CONNECT to our local upstream test server succeeds and relays traffic.
	conn2, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = io.WriteString(conn2, "CONNECT "+upstreamHostPort+" HTTP/1.1\r\nHost: "+upstreamHostPort+"\r\n\r\n")
	br2 := bufio.NewReader(conn2)
	resp2, err := http.ReadResponse(br2, &http.Request{Method: http.MethodConnect})
	if err != nil || resp2.StatusCode != http.StatusOK {
		_ = conn2.Close()
		t.Fatalf("expected 200 Connection Established, got %v / %v", resp2, err)
	}
	_, _ = io.WriteString(conn2, "GET / HTTP/1.1\r\nHost: "+upstreamHostPort+"\r\nConnection: close\r\n\r\n")
	body2, err := io.ReadAll(br2)
	_ = conn2.Close()
	if err != nil || !strings.Contains(string(body2), "onevpn-upstream-ok") {
		t.Fatalf("expected relayed upstream body, got %q (err=%v)", string(body2), err)
	}

	// C. SOCKS5 CONNECT to blocked ad domain -> reply code 0x02 (not allowed by ruleset).
	sConn, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = sConn.Write([]byte{0x05, 0x01, 0x00})
	greet := make([]byte, 2)
	if _, err := io.ReadFull(sConn, greet); err != nil || greet[0] != 0x05 || greet[1] != 0x00 {
		_ = sConn.Close()
		t.Fatalf("SOCKS5 greeting failed: %v %v", greet, err)
	}
	domain := "sub.ads.blocked.test"
	reqBuf := bytes.NewBuffer([]byte{0x05, 0x01, 0x00, 0x03, byte(len(domain))})
	reqBuf.WriteString(domain)
	_ = binary.Write(reqBuf, binary.BigEndian, uint16(443))
	_, _ = sConn.Write(reqBuf.Bytes())
	rep := make([]byte, 10)
	if _, err := io.ReadFull(sConn, rep); err != nil {
		_ = sConn.Close()
		t.Fatalf("SOCKS5 reply read failed: %v", err)
	}
	_ = sConn.Close()
	if rep[1] != 0x02 {
		t.Fatalf("expected SOCKS5 ruleset block 0x02, got 0x%02x", rep[1])
	}

	// D. SOCKS5 CONNECT to upstream test server succeeds and relays HTTP traffic.
	upHost, upPortStr, _ := net.SplitHostPort(upstreamHostPort)
	upPort, _ := strconv.Atoi(upPortStr)
	sConn2, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = sConn2.Write([]byte{0x05, 0x01, 0x00})
	if _, err := io.ReadFull(sConn2, greet); err != nil {
		_ = sConn2.Close()
		t.Fatal(err)
	}
	parsedIP := net.ParseIP(upHost)
	var req2 *bytes.Buffer
	if ip4 := parsedIP.To4(); ip4 != nil {
		req2 = bytes.NewBuffer([]byte{0x05, 0x01, 0x00, 0x01})
		req2.Write(ip4)
	} else {
		req2 = bytes.NewBuffer([]byte{0x05, 0x01, 0x00, 0x04})
		req2.Write(parsedIP.To16())
	}
	_ = binary.Write(req2, binary.BigEndian, uint16(upPort))
	_, _ = sConn2.Write(req2.Bytes())
	if _, err := io.ReadFull(sConn2, rep); err != nil || rep[1] != 0x00 {
		_ = sConn2.Close()
		t.Fatalf("SOCKS5 upstream connect failed: rep=%v err=%v", rep, err)
	}
	_, _ = io.WriteString(sConn2, "GET / HTTP/1.1\r\nHost: "+upstreamHostPort+"\r\nConnection: close\r\n\r\n")
	sBody, err := io.ReadAll(sConn2)
	_ = sConn2.Close()
	if err != nil || !strings.Contains(string(sBody), "onevpn-upstream-ok") {
		t.Fatalf("expected SOCKS5 relayed upstream body, got %q (err=%v)", string(sBody), err)
	}

	// E. Proxy blocks attempts to reach its own Control API port via any loopback/unspecified alias (self-SSRF guard).
	_, ctrlPort, _ := net.SplitHostPort(d.ControlAddr())
	for _, selfTarget := range []string{
		d.ControlAddr(),
		"0.0.0.0:" + ctrlPort,
		"[::ffff:127.0.0.1]:" + ctrlPort,
		"sub.localhost:" + ctrlPort,
	} {
		selfConn, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = io.WriteString(selfConn, "CONNECT "+selfTarget+" HTTP/1.1\r\nHost: "+selfTarget+"\r\n\r\n")
		selfResp, err := http.ReadResponse(bufio.NewReader(selfConn), &http.Request{Method: http.MethodConnect})
		_ = selfConn.Close()
		if err != nil || selfResp.StatusCode != http.StatusForbidden {
			t.Fatalf("expected 403 when proxying to %s, got %v (err=%v)", selfTarget, selfResp, err)
		}
	}

	// F. Enable LANBypass and verify loopback upstream request is counted as bypassed.
	if _, err := d.UpdateSettings(context.Background(), SettingsPatch{
		LANBypass: &tTrue,
	}); err != nil {
		t.Fatal(err)
	}
	bConn, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = io.WriteString(bConn, "CONNECT "+upstreamHostPort+" HTTP/1.1\r\nHost: "+upstreamHostPort+"\r\n\r\n")
	bReader := bufio.NewReader(bConn)
	bResp, err := http.ReadResponse(bReader, &http.Request{Method: http.MethodConnect})
	if err != nil || bResp.StatusCode != http.StatusOK {
		_ = bConn.Close()
		t.Fatalf("expected bypassed CONNECT 200 OK, got %v / %v", bResp, err)
	}
	_, _ = io.WriteString(bConn, "GET / HTTP/1.1\r\nHost: "+upstreamHostPort+"\r\nConnection: close\r\n\r\n")
	_, _ = io.ReadAll(bReader)
	_ = bConn.Close()

	// G. Verify counters recorded blocked, proxied, and bypassed connections.
	finalStatus := d.Status()
	if finalStatus.Stats.BlockedAdsAndTrackers < 2 {
		t.Fatalf("expected >= 2 blocked requests, got %d", finalStatus.Stats.BlockedAdsAndTrackers)
	}
	if finalStatus.Stats.ProxiedRequests < 2 {
		t.Fatalf("expected >= 2 proxied requests, got %d", finalStatus.Stats.ProxiedRequests)
	}
	if finalStatus.Stats.BypassedRequests < 1 {
		t.Fatalf("expected >= 1 bypassed request, got %d", finalStatus.Stats.BypassedRequests)
	}
}

// fakeTunnelAdapter reports a real session. Its dials fail unless passThrough is
// set, which stands in for a working tunnel by dialing loopback test servers.
type fakeTunnelAdapter struct {
	passThrough bool
	simulated   bool
	failStart   atomic.Bool
	dials       atomic.Int64
}

func (a *fakeTunnelAdapter) Info() failover.AdapterInfo {
	return failover.AdapterInfo{
		Name:      "fake-tunnel",
		License:   "MIT",
		Protocols: []config.Protocol{config.ProtocolMASQUE},
		Available: true,
	}
}

func (a *fakeTunnelAdapter) Supports(proto config.Protocol) bool { return proto.Valid() }

func (a *fakeTunnelAdapter) Start(_ context.Context, _ config.TunnelConfig, proto config.Protocol) (*failover.Session, error) {
	if a.failStart.Load() {
		return nil, errors.New("fake tunnel down")
	}
	return &failover.Session{
		Protocol:       proto,
		AdapterName:    "fake-tunnel",
		AdapterLicense: "MIT",
		Simulated:      a.simulated,
		StartedAt:      time.Now().UTC(),
	}, nil
}

func (a *fakeTunnelAdapter) Stop(context.Context) error { return nil }

func (a *fakeTunnelAdapter) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	a.dials.Add(1)
	if a.passThrough {
		return (&net.Dialer{}).DialContext(ctx, network, address)
	}
	return nil, errors.New("fake tunnel dial failed")
}

func newDaemonWithAdapter(t *testing.T, adapter failover.TunnelAdapter, killSwitch bool) *Daemon {
	t.Helper()
	reg := failover.NewRegistry()
	if err := reg.Register(adapter); err != nil {
		t.Fatal(err)
	}
	d, err := New(Options{
		ControlAddr: "127.0.0.1:0",
		ProxyAddr:   "127.0.0.1:0",
		Registry:    reg,
	})
	if err != nil {
		t.Fatal(err)
	}
	// Loopback targets must not match the LAN bypass rule.
	lanBypass := false
	if _, err := d.UpdateSettings(context.Background(), SettingsPatch{
		KillSwitch: &killSwitch,
		LANBypass:  &lanBypass,
	}); err != nil {
		t.Fatal(err)
	}
	return d
}

func startTestDaemon(t *testing.T, d *Daemon) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	if err := d.Start(ctx); err != nil {
		cancel()
		t.Fatal(err)
	}
	t.Cleanup(func() {
		sCtx, sCancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer sCancel()
		_ = d.Shutdown(sCtx)
		cancel()
	})
}

// newUntouchedTarget returns a loopback address and a check that nothing connected.
// Completed connections wait in the listen backlog, so Accept would return them.
func newUntouchedTarget(t *testing.T) (string, func()) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	return ln.Addr().String(), func() {
		t.Helper()
		if err := ln.(*net.TCPListener).SetDeadline(time.Now().Add(100 * time.Millisecond)); err != nil {
			t.Fatal(err)
		}
		conn, err := ln.Accept()
		if err == nil {
			_ = conn.Close()
			t.Fatal("LEAK: target received a direct connection")
		}
		var netErr net.Error
		if !errors.As(err, &netErr) || !netErr.Timeout() {
			t.Fatalf("expected accept timeout, got %v", err)
		}
	}
}

func dialTestProxy(t *testing.T, proxyAddr string) net.Conn {
	t.Helper()
	conn, err := net.DialTimeout("tcp", proxyAddr, 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
	return conn
}

func httpProxyStatus(t *testing.T, proxyAddr, method, target string) int {
	t.Helper()
	conn := dialTestProxy(t, proxyAddr)
	defer conn.Close()
	uri := target
	if method != http.MethodConnect {
		uri = "http://" + target + "/"
	}
	if _, err := io.WriteString(conn, method+" "+uri+" HTTP/1.1\r\nHost: "+target+"\r\n\r\n"); err != nil {
		t.Fatal(err)
	}
	resp, err := http.ReadResponse(bufio.NewReader(conn), &http.Request{Method: method})
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	return resp.StatusCode
}

func socks5ReplyCode(t *testing.T, proxyAddr, target string) byte {
	t.Helper()
	host, portStr, err := net.SplitHostPort(target)
	if err != nil {
		t.Fatal(err)
	}
	port, err := strconv.Atoi(portStr)
	if err != nil {
		t.Fatal(err)
	}
	conn := dialTestProxy(t, proxyAddr)
	defer conn.Close()
	if _, err := conn.Write([]byte{0x05, 0x01, 0x00}); err != nil {
		t.Fatal(err)
	}
	greet := make([]byte, 2)
	if _, err := io.ReadFull(conn, greet); err != nil {
		t.Fatal(err)
	}
	req := append([]byte{0x05, 0x01, 0x00, 0x01}, net.ParseIP(host).To4()...)
	req = append(req, byte(port>>8), byte(port))
	if _, err := conn.Write(req); err != nil {
		t.Fatal(err)
	}
	rep := make([]byte, 10)
	if _, err := io.ReadFull(conn, rep); err != nil {
		t.Fatal(err)
	}
	return rep[1]
}

func TestLeakDefaultDaemonRefusesTunnelModes(t *testing.T) {
	for _, mode := range []config.MasterMode{config.ModeSpeed, config.ModeMask} {
		t.Run(string(mode), func(t *testing.T) {
			d, err := New(Options{})
			if err != nil {
				t.Fatal(err)
			}
			if _, err := d.SetMode(context.Background(), mode); err == nil {
				t.Fatal("expected SetMode to fail without a real adapter")
			}
			if st := d.Status(); st.Connected || st.State != "disconnected" {
				t.Fatalf("expected disconnected, got connected=%v state=%q", st.Connected, st.State)
			}
			if _, err := New(Options{InitialMode: mode}); err == nil {
				t.Fatal("expected New with a tunnel InitialMode to fail")
			}
		})
	}
}

func TestLeakSimulatedAdapterRejected(t *testing.T) {
	for _, mode := range []config.MasterMode{config.ModeSpeed, config.ModeMask} {
		t.Run(string(mode), func(t *testing.T) {
			d := newDaemonWithAdapter(t, &fakeTunnelAdapter{simulated: true}, false)
			if _, err := d.SetMode(context.Background(), mode); !errors.Is(err, errNoTunnel) {
				t.Fatalf("expected errNoTunnel, got %v", err)
			}
			if d.controller.ActiveSession() != nil || d.controller.ActiveAdapter() != nil {
				t.Fatal("simulated session was not disconnected")
			}
			if d.Status().Connected {
				t.Fatal("expected Connected=false")
			}
		})
	}
}

func TestKillSwitchProxyRefusesDirectDial(t *testing.T) {
	cases := []struct {
		name       string
		mode       config.MasterMode
		killSwitch bool
	}{
		{"off with kill switch", config.ModeOff, true},
		{"dns with kill switch", config.ModeDNS, true},
		{"speed tunnel dropped", config.ModeSpeed, false},
		{"mask tunnel dropped", config.ModeMask, false},
		{"mask tunnel dropped with kill switch", config.ModeMask, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			ctx := context.Background()
			d := newDaemonWithAdapter(t, &fakeTunnelAdapter{}, tc.killSwitch)
			startTestDaemon(t, d)
			if _, err := d.SetMode(ctx, tc.mode); err != nil {
				t.Fatal(err)
			}
			// Drop the tunnel without changing the selected mode.
			if err := d.controller.Disconnect(ctx); err != nil {
				t.Fatal(err)
			}

			target, assertUntouched := newUntouchedTarget(t)
			conn, err := d.dialTarget(ctx, target, false)
			if conn != nil {
				_ = conn.Close()
			}
			if !errors.Is(err, errNoTunnel) {
				t.Fatalf("dialTarget: expected errNoTunnel, got %v", err)
			}
			for _, method := range []string{http.MethodConnect, http.MethodGet} {
				if code := httpProxyStatus(t, d.ProxyAddr(), method, target); code != http.StatusBadGateway {
					t.Fatalf("%s: expected 502, got %d", method, code)
				}
			}
			if rep := socks5ReplyCode(t, d.ProxyAddr(), target); rep != 0x05 {
				t.Fatalf("SOCKS5: expected reply 0x05, got 0x%02x", rep)
			}
			assertUntouched()
			if got := d.Status().Stats.ProxiedRequests; got != 0 {
				t.Fatalf("refused dials were counted as proxied: %d", got)
			}
		})
	}
}

func TestLeakAdapterDialFailureDoesNotFallBack(t *testing.T) {
	adapter := &fakeTunnelAdapter{}
	d := newDaemonWithAdapter(t, adapter, false)
	startTestDaemon(t, d)
	if _, err := d.SetMode(context.Background(), config.ModeMask); err != nil {
		t.Fatal(err)
	}
	target, assertUntouched := newUntouchedTarget(t)
	if code := httpProxyStatus(t, d.ProxyAddr(), http.MethodConnect, target); code != http.StatusBadGateway {
		t.Fatalf("expected 502, got %d", code)
	}
	assertUntouched()
	if got := adapter.dials.Load(); got != 1 {
		t.Fatalf("expected 1 adapter dial, got %d", got)
	}
	if got := d.Status().Stats.ProxiedRequests; got != 1 {
		t.Fatalf("expected 1 proxied request, got %d", got)
	}
}

func TestKillSwitchKeepsIntendedDirectPaths(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()

	cases := []struct {
		name         string
		mode         config.MasterMode
		killSwitch   bool
		bypass       bool
		wantBypassed int64
	}{
		{"explicit bypass with kill switch", config.ModeMask, true, true, 1},
		{"off without kill switch", config.ModeOff, false, false, 0},
		{"dns without kill switch", config.ModeDNS, false, false, 0},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			d := newDaemonWithAdapter(t, &fakeTunnelAdapter{}, tc.killSwitch)
			if _, err := d.SetMode(context.Background(), tc.mode); err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			conn, err := d.dialTarget(ctx, ln.Addr().String(), tc.bypass)
			if err != nil {
				t.Fatalf("expected direct dial to succeed: %v", err)
			}
			_ = conn.Close()
			stats := d.Status().Stats
			if stats.BypassedRequests != tc.wantBypassed || stats.ProxiedRequests != 0 {
				t.Fatalf("unexpected counters: %+v", stats)
			}
		})
	}
}

func TestLeakImportProfileSurfacesReconnectError(t *testing.T) {
	ctx := context.Background()
	adapter := &fakeTunnelAdapter{}
	d := newDaemonWithAdapter(t, adapter, false)
	if _, err := d.SetMode(ctx, config.ModeSpeed); err != nil {
		t.Fatal(err)
	}
	adapter.failStart.Store(true)

	prof, status, err := d.ImportProfile("vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&type=tcp#Edge-Test")
	if !errors.Is(err, failover.ErrAllAttemptsFailed) {
		t.Fatalf("expected reconnect error, got %v", err)
	}
	if prof != nil || status.Connected {
		t.Fatalf("expected nil profile and disconnected status, got %v connected=%v", prof, status.Connected)
	}
	if len(status.CustomProfiles) != 1 {
		t.Fatalf("expected profile to stay stored, got %d", len(status.CustomProfiles))
	}

	target, assertUntouched := newUntouchedTarget(t)
	conn, err := d.dialTarget(ctx, target, false)
	if conn != nil {
		_ = conn.Close()
	}
	if !errors.Is(err, errNoTunnel) {
		t.Fatalf("expected errNoTunnel after failed reconnect, got %v", err)
	}
	assertUntouched()
}

func TestEmbeddedDesktopUIParity(t *testing.T) {
	diskPath := filepath.Join("..", "..", "..", "..", "desktop", "ui", "index.html")
	diskBytes, err := os.ReadFile(diskPath)
	if err != nil {
		t.Skip("desktop/ui/index.html not adjacent; skipping parity check")
	}
	embeddedBytes, err := embeddedUI.ReadFile("ui/index.html")
	if err != nil {
		t.Fatal(err)
	}
	diskNorm := strings.ReplaceAll(string(diskBytes), "\r\n", "\n")
	embNorm := strings.ReplaceAll(string(embeddedBytes), "\r\n", "\n")
	if diskNorm != embNorm {
		t.Fatal("core/go/pkg/daemon/ui/index.html diverged from desktop/ui/index.html")
	}
}
