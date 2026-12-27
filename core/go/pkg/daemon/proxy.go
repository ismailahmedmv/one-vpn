package daemon

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/routing"
)

const (
	proxyHeaderTimeout = 15 * time.Second
	proxyDialTimeout   = 10 * time.Second
)

func (d *Daemon) serveProxy(ln net.Listener) {
	for {
		conn, err := ln.Accept()
		if err != nil {
			select {
			case <-d.stopCh:
				return
			default:
				if errors.Is(err, net.ErrClosed) {
					return
				}
				continue
			}
		}
		d.trackProxyConn(conn)
		d.wg.Add(1)
		go func(c net.Conn) {
			defer d.wg.Done()
			defer d.untrackProxyConn(c)
			d.handleProxyConn(c)
		}(conn)
	}
}

func (d *Daemon) trackProxyConn(c net.Conn) {
	d.connsMu.Lock()
	d.activeConns[c] = struct{}{}
	d.connsMu.Unlock()
}

func (d *Daemon) untrackProxyConn(c net.Conn) {
	d.connsMu.Lock()
	delete(d.activeConns, c)
	d.connsMu.Unlock()
}

func (d *Daemon) closeAllProxyConns() {
	d.connsMu.Lock()
	for c := range d.activeConns {
		_ = c.Close()
	}
	d.connsMu.Unlock()
}

// handleProxyConn multiplexes SOCKS5 (first byte 0x05) and HTTP / HTTP CONNECT
// traffic on the same loopback proxy port (127.0.0.1:10808) with zero traffic logging.
func (d *Daemon) handleProxyConn(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(proxyHeaderTimeout))

	br := bufio.NewReader(conn)
	first, err := br.Peek(1)
	if err != nil || len(first) == 0 {
		return
	}
	if first[0] == 0x05 {
		d.handleSOCKS5(conn, br)
		return
	}
	d.handleHTTPProxy(conn, br)
}

func (d *Daemon) evaluateTarget(host string) (blocked bool, bypass bool) {
	d.mu.RLock()
	blockAds := d.cfg.BlockAds
	blockTrackers := d.cfg.BlockTrackers
	opts := routing.BypassOptions{
		Profile:               d.cfg.RoutingProfile,
		RegionalDirectEnabled: d.cfg.Routing.BypassRegionalDirect,
		LANBypass:             d.cfg.Routing.BypassLAN,
		CustomRules:           append([]string(nil), d.cfg.Routing.CustomRules...),
		SelectedAppIDs:        append([]string(nil), d.cfg.Routing.SelectedAppIDs...),
		SplitMode:             d.cfg.Routing.SplitMode,
	}
	d.mu.RUnlock()

	if d.rules.ShouldBlockDomain(host, blockAds, blockTrackers) {
		return true, false
	}
	return false, d.rules.ShouldBypass(host, opts)
}

// isSelfEndpoint blocks proxying back into One VPN's own control API or proxy port.
func (d *Daemon) isSelfEndpoint(targetAddr string) bool {
	targetHost, targetPort, err := net.SplitHostPort(targetAddr)
	if err != nil {
		return false
	}
	if !isLoopbackHost(targetHost) {
		return false
	}
	for _, localAddr := range []string{d.ControlAddr(), d.ProxyAddr()} {
		_, localPort, err := net.SplitHostPort(localAddr)
		if err == nil && localPort == targetPort {
			return true
		}
	}
	return false
}

func isLoopbackHost(host string) bool {
	clean := strings.ToLower(strings.TrimSuffix(strings.Trim(strings.TrimSpace(host), "[]"), "."))
	if clean == "localhost" || strings.HasSuffix(clean, ".localhost") {
		return true
	}
	ip, err := netip.ParseAddr(clean)
	if err != nil {
		return false
	}
	if ip.Is4In6() {
		ip = ip.Unmap()
	}
	if ip.Is4() && ip.As4()[0] == 0 {
		return true
	}
	return ip.IsLoopback() || ip.IsUnspecified()
}

// dialTarget fails closed. Explicit bypass rules always dial directly. All other
// traffic uses a usable tunnel, and may go direct only in Off or DNS mode with
// the kill switch disabled, and never after a tunnel mode failed to start.
func (d *Daemon) dialTarget(ctx context.Context, targetAddr string, bypass bool) (net.Conn, error) {
	if bypass {
		d.bypassedCount.Add(1)
		return d.directDialer.DialContext(ctx, "tcp", targetAddr)
	}

	d.mu.RLock()
	mode := d.mode
	killSwitch := d.cfg.KillSwitch
	tunnelWanted := d.tunnelWanted
	epoch := d.directEpoch
	d.mu.RUnlock()

	sess := d.controller.ActiveSession()
	adapter := d.controller.ActiveAdapter()
	if adapter != nil {
		if !tunnelUsable(sess) {
			return nil, errNoTunnel
		}
		d.proxiedCount.Add(1)
		return adapter.DialContext(ctx, "tcp", targetAddr)
	}

	if killSwitch || tunnelWanted || mode == config.ModeSpeed || mode == config.ModeMask {
		return nil, errNoTunnel
	}
	conn, err := d.directDialer.DialContext(ctx, "tcp", targetAddr)
	if err != nil {
		return nil, err
	}
	d.connsMu.Lock()
	d.directConns[conn] = struct{}{}
	d.connsMu.Unlock()

	// The epoch is bumped before connections are closed, so a dial that raced
	// with the change is caught either here or by closeDirectConns.
	d.mu.RLock()
	stale := d.directEpoch != epoch
	d.mu.RUnlock()
	if stale {
		d.closeUpstream(conn)
		return nil, errNoTunnel
	}
	return conn, nil
}

// closeUpstream closes conn and forgets it if it was a tracked direct connection.
func (d *Daemon) closeUpstream(conn net.Conn) {
	d.connsMu.Lock()
	delete(d.directConns, conn)
	d.connsMu.Unlock()
	_ = conn.Close()
}

// closeDirectConns drops connections opened from the user's real IP before the
// tunnel or kill switch came on. Connections allowed by a bypass rule stay open.
func (d *Daemon) closeDirectConns() {
	d.connsMu.Lock()
	defer d.connsMu.Unlock()
	for conn := range d.directConns {
		_ = conn.Close()
		delete(d.directConns, conn)
	}
}

func (d *Daemon) handleSOCKS5(conn net.Conn, br *bufio.Reader) {
	header := make([]byte, 2)
	if _, err := io.ReadFull(br, header); err != nil {
		return
	}
	if header[0] != 0x05 {
		return
	}
	methods := make([]byte, int(header[1]))
	if _, err := io.ReadFull(br, methods); err != nil {
		return
	}
	noAuthOffered := false
	for _, m := range methods {
		if m == 0x00 {
			noAuthOffered = true
			break
		}
	}
	if !noAuthOffered {
		_, _ = conn.Write([]byte{0x05, 0xFF})
		return
	}
	if _, err := conn.Write([]byte{0x05, 0x00}); err != nil {
		return
	}

	req := make([]byte, 4)
	if _, err := io.ReadFull(br, req); err != nil {
		return
	}
	if req[0] != 0x05 {
		return
	}
	if req[1] != 0x01 { // CONNECT only
		writeSOCKS5Reply(conn, 0x07)
		return
	}

	var host string
	switch req[3] {
	case 0x01: // IPv4
		addr := make([]byte, 4)
		if _, err := io.ReadFull(br, addr); err != nil {
			return
		}
		host = net.IP(addr).String()
	case 0x03: // Domain
		lenBuf, err := br.ReadByte()
		if err != nil {
			return
		}
		domain := make([]byte, int(lenBuf))
		if _, err := io.ReadFull(br, domain); err != nil {
			return
		}
		host = string(domain)
	case 0x04: // IPv6
		addr := make([]byte, 16)
		if _, err := io.ReadFull(br, addr); err != nil {
			return
		}
		host = net.IP(addr).String()
	default:
		writeSOCKS5Reply(conn, 0x08)
		return
	}

	portBuf := make([]byte, 2)
	if _, err := io.ReadFull(br, portBuf); err != nil {
		return
	}
	port := binary.BigEndian.Uint16(portBuf)
	if port == 0 {
		writeSOCKS5Reply(conn, 0x02)
		return
	}
	targetAddr := net.JoinHostPort(host, strconv.Itoa(int(port)))

	if d.isSelfEndpoint(targetAddr) {
		writeSOCKS5Reply(conn, 0x02)
		return
	}

	blocked, bypass := d.evaluateTarget(host)
	if blocked {
		d.blockedCount.Add(1)
		writeSOCKS5Reply(conn, 0x02)
		return
	}

	_ = conn.SetDeadline(time.Time{})
	dialCtx, cancel := context.WithTimeout(context.Background(), proxyDialTimeout)
	upstream, err := d.dialTarget(dialCtx, targetAddr, bypass)
	cancel()
	if err != nil {
		writeSOCKS5Reply(conn, 0x05)
		return
	}
	defer d.closeUpstream(upstream)

	writeSOCKS5Reply(conn, 0x00)
	relayBidirectional(br, conn, upstream)
}

func writeSOCKS5Reply(conn net.Conn, rep byte) {
	_, _ = conn.Write([]byte{0x05, rep, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
}

func (d *Daemon) handleHTTPProxy(conn net.Conn, br *bufio.Reader) {
	req, err := http.ReadRequest(br)
	if err != nil {
		return
	}

	defaultPort := "80"
	rawTarget := req.URL.Host
	if req.Method == http.MethodConnect {
		defaultPort = "443"
		rawTarget = req.Host
	} else {
		if rawTarget == "" {
			rawTarget = req.Host
		}
		if strings.EqualFold(req.URL.Scheme, "https") {
			defaultPort = "443"
		}
	}

	host, port, err := splitTargetHostPort(rawTarget, defaultPort)
	if err != nil || host == "" {
		_, _ = io.WriteString(conn, "HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n")
		return
	}
	targetAddr := net.JoinHostPort(host, port)

	if d.isSelfEndpoint(targetAddr) {
		_, _ = io.WriteString(conn, "HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\nLoopback target blocked\n")
		return
	}

	blocked, bypass := d.evaluateTarget(host)
	if blocked {
		d.blockedCount.Add(1)
		_, _ = io.WriteString(conn, "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nX-OneVPN-Blocked: dns-filter\r\nConnection: close\r\n\r\nBlocked by One VPN filter\n")
		return
	}

	_ = conn.SetDeadline(time.Time{})
	dialCtx, cancel := context.WithTimeout(context.Background(), proxyDialTimeout)
	upstream, err := d.dialTarget(dialCtx, targetAddr, bypass)
	cancel()
	if err != nil {
		_, _ = io.WriteString(conn, "HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
		return
	}
	defer d.closeUpstream(upstream)

	if req.Method == http.MethodConnect {
		if _, err := io.WriteString(conn, "HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
			return
		}
		relayBidirectional(br, conn, upstream)
		return
	}

	// Plain HTTP proxy forwarding.
	req.RequestURI = ""
	req.Header.Del("Proxy-Connection")
	req.Header.Del("Proxy-Authorization")
	req.Header.Del("Proxy-Authenticate")
	req.Header.Set("Connection", "close")

	if err := req.Write(upstream); err != nil {
		return
	}
	_, _ = io.Copy(conn, upstream)
}

func splitTargetHostPort(raw, defaultPort string) (string, string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", "", errors.New("empty target")
	}
	if h, p, err := net.SplitHostPort(trimmed); err == nil {
		if p == "" {
			p = defaultPort
		}
		return strings.Trim(h, "[]"), p, nil
	}
	return strings.Trim(trimmed, "[]"), defaultPort, nil
}

type closeWriter interface {
	CloseWrite() error
}

func closeWrite(c net.Conn) {
	if cw, ok := c.(closeWriter); ok {
		_ = cw.CloseWrite()
		return
	}
	_ = c.Close()
}

func relayBidirectional(clientReader io.Reader, clientConn, upstreamConn net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		_, _ = io.Copy(upstreamConn, clientReader)
		closeWrite(upstreamConn)
	}()
	go func() {
		defer wg.Done()
		_, _ = io.Copy(clientConn, upstreamConn)
		closeWrite(clientConn)
	}()
	wg.Wait()
}
