package onevpncore

import (
	"bytes"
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
	"sync"
	"sync/atomic"
	"time"

	"github.com/Diniboy1123/usque/api"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/waiter"
)

const (
	socksTunNICID        tcpip.NICID = 1
	socksTunDialTimeout              = 30 * time.Second
	socksTunDNSMaxBytes              = 4096
	socksTunMaxInflight              = 512

	socksTunDoHTimeout      = 8 * time.Second // per endpoint, tried in order
	socksTunDoHMaxActive    = 32
	socksTunDoHMaxQueued    = 256
	socksTunDoHMaxWaiters   = 16
	socksTunDNSCacheEntries = 512
	socksTunDNSDefaultTTL   = 60
	socksTunDNSMaxTTL       = 300

	socksTunRelayIdle    = 5 * time.Minute
	socksTunRelayRefresh = 15 * time.Second
	socksTunRelayBufSize = 16 * 1024
)

var socksTunDoHEndpoints = []string{
	"https://1.1.1.1/dns-query",
	"https://9.9.9.9/dns-query",
	"https://8.8.8.8/dns-query",
}

// SocksTunnel bridges an OS TUN device or PacketBridge to a loopback SOCKS5 proxy
// (such as embedded Arti Tor) using the Apache-2.0 gVisor TCP/IP user-space stack.
// TCP flows are forwarded over SOCKS5; UDP/53 DNS queries are either blocked
// locally with NXDOMAIN or resolved via DoH over SOCKS5 to prevent DNS leaks.
type SocksTunnel struct {
	cancel  context.CancelFunc
	netStack *stack.Stack
	linkEP  *channel.Endpoint
	closer  io.Closer
	running atomic.Bool
	once    sync.Once
}

// StartSocksTunFdEx starts a gVisor TUN-to-SOCKS5 tunnel bound to an Android TUN fd.
// Ownership of tunFd transfers to SocksTunnel and is closed on Stop.
func StartSocksTunFdEx(
	socksAddr string,
	tunFd int,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*SocksTunnel, error) {
	if tunFd < 0 {
		return nil, errors.New("invalid TUN file descriptor")
	}
	f := os.NewFile(uintptr(tunFd), "onevpn-socks-tun")
	if f == nil {
		return nil, errors.New("unable to wrap TUN file descriptor")
	}
	t, err := startSocksTun(socksAddr, &fdTunnelDevice{file: f}, f, blockAds, blockTrackers, mtu)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	return t, nil
}

// StartSocksTunBridgeEx starts a gVisor TUN-to-SOCKS5 tunnel bound to a platform
// PacketBridge (such as iOS NEPacketTunnelFlow).
func StartSocksTunBridgeEx(
	socksAddr string,
	bridge PacketBridge,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*SocksTunnel, error) {
	if bridge == nil {
		return nil, errors.New("PacketBridge is required")
	}
	return startSocksTun(socksAddr, &bridgeTunnelDevice{bridge: bridge}, nil, blockAds, blockTrackers, mtu)
}

func (t *SocksTunnel) Stop() {
	if t == nil {
		return
	}
	t.once.Do(func() {
		t.running.Store(false)
		if t.cancel != nil {
			t.cancel()
		}
		if t.linkEP != nil {
			t.linkEP.Close()
		}
		if t.netStack != nil {
			t.netStack.Close()
		}
		if t.closer != nil {
			_ = t.closer.Close()
		}
	})
}

func (t *SocksTunnel) IsRunning() bool {
	if t == nil {
		return false
	}
	return t.running.Load()
}

func startSocksTun(
	socksAddr string,
	dev api.TunnelDevice,
	closer io.Closer,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*SocksTunnel, error) {
	socksAddr = strings.TrimSpace(socksAddr)
	if socksAddr == "" {
		return nil, errors.New("socksAddr is required")
	}
	if mtu < 1280 || mtu > 1500 {
		mtu = defaultMTU
	}

	netStack := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol},
	})

	linkEP := channel.New(512, uint32(mtu), "")
	if tcpipErr := netStack.CreateNIC(socksTunNICID, linkEP); tcpipErr != nil {
		netStack.Close()
		return nil, fmt.Errorf("create gVisor NIC: %s", tcpipErr)
	}
	if tcpipErr := netStack.SetPromiscuousMode(socksTunNICID, true); tcpipErr != nil {
		netStack.Close()
		return nil, fmt.Errorf("set promiscuous mode: %s", tcpipErr)
	}
	if tcpipErr := netStack.SetSpoofing(socksTunNICID, true); tcpipErr != nil {
		netStack.Close()
		return nil, fmt.Errorf("set spoofing: %s", tcpipErr)
	}
	netStack.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: socksTunNICID},
		{Destination: header.IPv6EmptySubnet, NIC: socksTunNICID},
	})

	ctx, cancel := context.WithCancel(context.Background())

	dohClient := &http.Client{
		Timeout: socksTunDialTimeout,
		Transport: &http.Transport{
			DialContext: func(dialCtx context.Context, _ string, addr string) (net.Conn, error) {
				boundedCtx, boundedCancel := context.WithTimeout(dialCtx, socksTunDialTimeout)
				defer boundedCancel()
				return dialSOCKS5(boundedCtx, socksAddr, addr)
			},
			ForceAttemptHTTP2:   true,
			MaxIdleConns:        8,
			IdleConnTimeout:     45 * time.Second,
			TLSHandshakeTimeout: 25 * time.Second,
		},
	}
	dnsResolver := newSocksDNSResolver(dohClient)

	fwd := tcp.NewForwarder(netStack, 0, socksTunMaxInflight, func(r *tcp.ForwarderRequest) {
		id := r.ID()
		targetAddr := net.JoinHostPort(id.LocalAddress.String(), strconv.Itoa(int(id.LocalPort)))

		// Dial SOCKS5 before completing the client TCP handshake so Happy Eyeballs
		// sees unreachable IPv6 destinations fail immediately and falls back to IPv4.
		dialCtx, dialCancel := context.WithTimeout(ctx, socksTunDialTimeout)
		remoteConn, err := dialSOCKS5(dialCtx, socksAddr, targetAddr)
		dialCancel()
		if err != nil {
			r.Complete(true)
			return
		}

		var wq waiter.Queue
		ep, tcpipErr := r.CreateEndpoint(&wq)
		if tcpipErr != nil {
			_ = remoteConn.Close()
			r.Complete(true)
			return
		}
		r.Complete(false)

		clientConn := gonet.NewTCPConn(&wq, ep)
		go func() {
			defer clientConn.Close()
			defer remoteConn.Close()
			relayBidirectional(clientConn, remoteConn)
		}()
	})
	netStack.SetTransportProtocolHandler(tcp.ProtocolNumber, fwd.HandlePacket)

	tunnel := &SocksTunnel{
		cancel:   cancel,
		netStack: netStack,
		linkEP:   linkEP,
		closer:   closer,
	}
	tunnel.running.Store(true)

	// Inbound loop: TUN/bridge -> DNS handler or gVisor TCP/IP stack.
	go func() {
		defer tunnel.running.Store(false)
		buf := make([]byte, 2048)
		nxScratch := make([]byte, 2048)
		var writeMu sync.Mutex
		writeSafe := func(pkt []byte) {
			writeMu.Lock()
			_ = dev.WritePacket(pkt)
			writeMu.Unlock()
		}

		// Outbound loop: gVisor stack -> TUN/bridge.
		go func() {
			for {
				pkt := linkEP.ReadContext(ctx)
				if pkt == nil {
					return
				}
				view := pkt.ToView()
				if view != nil {
					raw := view.AsSlice()
					if len(raw) > 0 {
						writeSafe(raw)
					}
					view.Release()
				}
				pkt.DecRef()
			}
		}()

		for {
			select {
			case <-ctx.Done():
				return
			default:
			}
			n, err := dev.ReadPacket(buf)
			if err != nil {
				return
			}
			if n <= 0 {
				continue
			}
			pkt := buf[:n]

			// Handle UDP/53 DNS locally (NXDOMAIN block or DoH over SOCKS5 Tor).
			if ipHdrLen, ok := udpDNSPayloadOffset(pkt); ok {
				if (blockAds || blockTrackers) {
					if qname, qok := parseDNSQueryName(pkt); qok && shouldBlockDomain(qname, blockAds, blockTrackers) {
						if resp := buildNXDOMAINPacket(pkt, nxScratch); len(resp) > 0 {
							writeSafe(resp)
							continue
						}
					}
				}
				queryCopy := make([]byte, n)
				copy(queryCopy, pkt)
				dnsResolver.handle(ctx, queryCopy[ipHdrLen+8:], func(respWire []byte) {
					if replyPkt := buildUDPDNSResponse(queryCopy, respWire); len(replyPkt) > 0 {
						writeSafe(replyPkt)
					}
				})
				continue
			}

			// Reject non-DNS UDP (e.g. QUIC) so clients fall back to TCP immediately.
			if reply, isUDP := buildUDPPortUnreachable(pkt); isUDP {
				if len(reply) > 0 {
					writeSafe(reply)
				}
				continue
			}

			version := pkt[0] >> 4
			var proto tcpip.NetworkProtocolNumber
			switch version {
			case 4:
				proto = header.IPv4ProtocolNumber
			case 6:
				proto = header.IPv6ProtocolNumber
			default:
				continue
			}

			pktCopy := make([]byte, n)
			copy(pktCopy, pkt)
			pb := stack.NewPacketBuffer(stack.PacketBufferOptions{
				Payload: buffer.MakeWithData(pktCopy),
			})
			linkEP.InjectInbound(proto, pb)
			pb.DecRef()
		}
	}()

	return tunnel, nil
}

func resolveDoHOverClient(ctx context.Context, client *http.Client, queryWire []byte) ([]byte, error) {
	if len(queryWire) < 12 {
		return nil, errors.New("DNS query too short")
	}
	var lastErr error
	for _, endpoint := range socksTunDoHEndpoints {
		reqCtx, cancel := context.WithTimeout(ctx, socksTunDoHTimeout)
		req, err := http.NewRequestWithContext(reqCtx, http.MethodPost, endpoint, bytes.NewReader(queryWire))
		if err != nil {
			cancel()
			lastErr = err
			continue
		}
		req.Header.Set("Content-Type", "application/dns-message")
		req.Header.Set("Accept", "application/dns-message")

		resp, err := client.Do(req)
		if err != nil {
			cancel()
			lastErr = err
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(resp.Body, socksTunDNSMaxBytes))
		_ = resp.Body.Close()
		cancel()
		if readErr == nil && resp.StatusCode >= 200 && resp.StatusCode < 300 && len(body) >= 12 {
			return body, nil
		}
		if readErr != nil {
			lastErr = readErr
		} else {
			lastErr = fmt.Errorf("DoH %s HTTP %d", endpoint, resp.StatusCode)
		}
	}
	if lastErr == nil {
		lastErr = errors.New("all DoH endpoints failed")
	}
	return nil, lastErr
}

var socksRelayBufPool = sync.Pool{
	New: func() any {
		b := make([]byte, socksTunRelayBufSize)
		return &b
	},
}

// socksRelayIdle shares one idle deadline across both conns, so a one-way
// transfer does not time out its silent direction.
type socksRelayIdle struct {
	mu      sync.Mutex
	a, b    net.Conn
	last    time.Time
	aborted bool
}

func (r *socksRelayIdle) touch() {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now()
	if r.aborted || now.Sub(r.last) < socksTunRelayRefresh {
		return
	}
	r.last = now
	_ = r.a.SetDeadline(now.Add(socksTunRelayIdle))
	_ = r.b.SetDeadline(now.Add(socksTunRelayIdle))
}

func (r *socksRelayIdle) abort() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.aborted = true
	past := time.Unix(1, 0)
	_ = r.a.SetDeadline(past)
	_ = r.b.SetDeadline(past)
}

func relayBidirectional(a, b net.Conn) {
	idle := &socksRelayIdle{a: a, b: b}
	idle.touch()

	var wg sync.WaitGroup
	wg.Add(2)
	copySide := func(dst, src net.Conn) {
		defer wg.Done()
		bufPtr := socksRelayBufPool.Get().(*[]byte)
		defer socksRelayBufPool.Put(bufPtr)
		buf := *bufPtr
		for {
			n, readErr := src.Read(buf)
			if n > 0 {
				idle.touch()
				if _, err := dst.Write(buf[:n]); err != nil {
					idle.abort()
					return
				}
				idle.touch()
			}
			if errors.Is(readErr, io.EOF) {
				if cw, ok := dst.(interface{ CloseWrite() error }); ok {
					_ = cw.CloseWrite()
				}
				return
			}
			if readErr != nil {
				idle.abort()
				return
			}
		}
	}
	go copySide(b, a)
	go copySide(a, b)
	wg.Wait()
}

// dialSOCKS5 dials targetAddr through an RFC 1928 no-auth SOCKS5 proxy.
func dialSOCKS5(ctx context.Context, proxyAddr, targetAddr string) (net.Conn, error) {
	host, portStr, err := net.SplitHostPort(targetAddr)
	if err != nil {
		return nil, fmt.Errorf("parse target address %q: %w", targetAddr, err)
	}
	port, err := strconv.Atoi(portStr)
	if err != nil || port <= 0 || port > 65535 {
		return nil, fmt.Errorf("invalid target port %q", portStr)
	}

	var d net.Dialer
	conn, err := d.DialContext(ctx, "tcp", proxyAddr)
	if err != nil {
		return nil, err
	}
	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	}
	defer func() {
		_ = conn.SetDeadline(time.Time{})
	}()

	// Greeting: SOCKS5, 1 auth method, NO AUTH (0x00).
	if _, err := conn.Write([]byte{0x05, 0x01, 0x00}); err != nil {
		_ = conn.Close()
		return nil, err
	}
	var greetReply [2]byte
	if _, err := io.ReadFull(conn, greetReply[:]); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if greetReply[0] != 0x05 || greetReply[1] != 0x00 {
		_ = conn.Close()
		return nil, fmt.Errorf("SOCKS5 greeting rejected: %x", greetReply)
	}

	// Build CONNECT request.
	req := make([]byte, 0, 22+len(host))
	req = append(req, 0x05, 0x01, 0x00)
	if ip := net.ParseIP(host); ip != nil {
		if v4 := ip.To4(); v4 != nil {
			req = append(req, 0x01)
			req = append(req, v4...)
		} else {
			req = append(req, 0x04)
			req = append(req, ip.To16()...)
		}
	} else {
		if len(host) == 0 || len(host) > 255 {
			_ = conn.Close()
			return nil, fmt.Errorf("invalid SOCKS5 domain length %d", len(host))
		}
		req = append(req, 0x03, byte(len(host)))
		req = append(req, host...)
	}
	req = append(req, byte(port>>8), byte(port))

	if _, err := conn.Write(req); err != nil {
		_ = conn.Close()
		return nil, err
	}

	var head [4]byte
	if _, err := io.ReadFull(conn, head[:]); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if head[0] != 0x05 || head[1] != 0x00 {
		_ = conn.Close()
		return nil, fmt.Errorf("SOCKS5 CONNECT failed with reply code 0x%02x", head[1])
	}

	// Drain bound address + port from reply.
	var discardLen int
	switch head[3] {
	case 0x01:
		discardLen = 4 + 2
	case 0x04:
		discardLen = 16 + 2
	case 0x03:
		var lenBuf [1]byte
		if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
			_ = conn.Close()
			return nil, err
		}
		discardLen = int(lenBuf[0]) + 2
	default:
		_ = conn.Close()
		return nil, fmt.Errorf("unexpected SOCKS5 reply ATYP 0x%02x", head[3])
	}
	if _, err := io.CopyN(io.Discard, conn, int64(discardLen)); err != nil {
		_ = conn.Close()
		return nil, err
	}

	return conn, nil
}

// buildUDPDNSResponse wraps raw DNS wire bytes into a valid IPv4/IPv6 UDP reply
// packet mirroring queryPkt with swapped source/destination addresses and ports.
func buildUDPDNSResponse(queryPkt, dnsResp []byte) []byte {
	ipHdrLen, ok := udpDNSPayloadOffset(queryPkt)
	if !ok || len(dnsResp) < 12 {
		return nil
	}
	udpHdr := queryPkt[ipHdrLen : ipHdrLen+8]
	version := queryPkt[0] >> 4
	respIPHdrLen := 20
	if version == 6 {
		respIPHdrLen = 40
	}
	udpLen := 8 + len(dnsResp)
	totalLen := respIPHdrLen + udpLen
	if totalLen > 65535 {
		return nil
	}

	resp := make([]byte, totalLen)
	copy(resp[respIPHdrLen+8:], dnsResp)

	respUDP := resp[respIPHdrLen : respIPHdrLen+8]
	copy(respUDP[0:2], udpHdr[2:4]) // src port = 53
	copy(respUDP[2:4], udpHdr[0:2]) // dst port = client port
	binary.BigEndian.PutUint16(respUDP[4:6], uint16(udpLen))

	if version == 4 {
		resp[0] = 0x45
		binary.BigEndian.PutUint16(resp[2:4], uint16(totalLen))
		resp[8] = 64
		resp[9] = 17
		copy(resp[12:16], queryPkt[16:20])
		copy(resp[16:20], queryPkt[12:16])
		binary.BigEndian.PutUint16(resp[10:12], ipv4HeaderChecksum(resp[:20]))
		binary.BigEndian.PutUint16(respUDP[6:8], udpChecksumIPv4(resp[12:16], resp[16:20], resp[20:totalLen]))
	} else {
		resp[0] = 0x60
		binary.BigEndian.PutUint16(resp[4:6], uint16(udpLen))
		resp[6] = 17
		resp[7] = 64
		copy(resp[8:24], queryPkt[24:40])
		copy(resp[24:40], queryPkt[8:24])
		binary.BigEndian.PutUint16(respUDP[6:8], udpChecksumIPv6(resp[8:24], resp[24:40], resp[40:totalLen]))
	}
	return resp
}

type socksDNSCacheEntry struct {
	wire    []byte
	stored  time.Time
	expires time.Time
}

type socksDNSWaiter struct {
	query []byte
	qEnd  int
	reply func([]byte)
}

type socksDNSCall struct {
	key     string
	wire    []byte
	waiters []socksDNSWaiter
}

// socksDNSResolver provides caching, in-flight dedup and bounded DoH concurrency.
type socksDNSResolver struct {
	client   *http.Client
	mu       sync.Mutex
	cache    map[string]socksDNSCacheEntry
	inflight map[string]*socksDNSCall
	queue    []*socksDNSCall
	active   int
}

func newSocksDNSResolver(client *http.Client) *socksDNSResolver {
	return &socksDNSResolver{
		client:   client,
		cache:    make(map[string]socksDNSCacheEntry),
		inflight: make(map[string]*socksDNSCall),
	}
}

func (r *socksDNSResolver) handle(ctx context.Context, query []byte, reply func([]byte)) {
	key, qEnd, ok := socksDNSQuestionKey(query)
	if !ok {
		reply(buildDNSServfail(query))
		return
	}

	now := time.Now()
	r.mu.Lock()
	if entry, hit := r.cache[key]; hit {
		if now.Before(entry.expires) {
			r.mu.Unlock()
			age := uint32(now.Sub(entry.stored) / time.Second)
			reply(adaptDNSResponse(entry.wire, query, qEnd, age))
			return
		}
		delete(r.cache, key)
	}

	waiter := socksDNSWaiter{query: query, qEnd: qEnd, reply: reply}
	if call, dup := r.inflight[key]; dup {
		if len(call.waiters) < socksTunDoHMaxWaiters {
			call.waiters = append(call.waiters, waiter)
		}
		r.mu.Unlock()
		return
	}
	if r.active >= socksTunDoHMaxActive && len(r.queue) >= socksTunDoHMaxQueued {
		r.mu.Unlock()
		reply(buildDNSServfail(query))
		return
	}

	wire := append([]byte(nil), query...)
	wire[0], wire[1] = 0, 0
	call := &socksDNSCall{key: key, wire: wire, waiters: []socksDNSWaiter{waiter}}
	r.inflight[key] = call
	if r.active < socksTunDoHMaxActive {
		r.active++
		go r.run(ctx, call)
	} else {
		r.queue = append(r.queue, call)
	}
	r.mu.Unlock()
}

func (r *socksDNSResolver) run(ctx context.Context, call *socksDNSCall) {
	for call != nil {
		wire, err := resolveDoHOverClient(ctx, r.client, call.wire)
		if err == nil {
			if key, _, ok := socksDNSQuestionKey(wire); !ok || key != call.key {
				err = errors.New("DoH response question mismatch")
			}
		}

		r.mu.Lock()
		delete(r.inflight, call.key)
		if err == nil {
			r.storeLocked(call.key, wire)
		}
		var next *socksDNSCall
		if len(r.queue) > 0 && ctx.Err() == nil {
			next = r.queue[0]
			r.queue[0] = nil
			r.queue = r.queue[1:]
		} else {
			r.active--
		}
		r.mu.Unlock()

		if ctx.Err() == nil {
			for _, w := range call.waiters {
				if err != nil {
					w.reply(buildDNSServfail(w.query))
				} else {
					w.reply(adaptDNSResponse(wire, w.query, w.qEnd, 0))
				}
			}
		}
		call = next
	}
}

func (r *socksDNSResolver) storeLocked(key string, wire []byte) {
	_, qEnd, ok := socksDNSQuestionKey(wire)
	if !ok || wire[2]&0x02 != 0 {
		return
	}
	if rcode := wire[3] & 0x0f; rcode != 0 && rcode != 3 {
		return
	}

	ttl := uint32(socksTunDNSMaxTTL)
	hasAnswer := false
	if !socksDNSWalkTTLs(wire, qEnd, func(answer bool, ttlOff int) {
		if answer {
			hasAnswer = true
			ttl = min(ttl, binary.BigEndian.Uint32(wire[ttlOff:ttlOff+4]))
		}
	}) {
		return
	}
	if !hasAnswer {
		ttl = socksTunDNSDefaultTTL
	}
	if ttl == 0 {
		return
	}

	now := time.Now()
	if _, exists := r.cache[key]; !exists && len(r.cache) >= socksTunDNSCacheEntries {
		var victim string
		var earliest time.Time
		for k, e := range r.cache {
			if earliest.IsZero() || e.expires.Before(earliest) {
				victim, earliest = k, e.expires
			}
		}
		delete(r.cache, victim)
	}
	r.cache[key] = socksDNSCacheEntry{
		wire:    wire,
		stored:  now,
		expires: now.Add(time.Duration(ttl) * time.Second),
	}
}

func socksDNSQuestionKey(msg []byte) (string, int, bool) {
	if len(msg) < 12 || binary.BigEndian.Uint16(msg[4:6]) != 1 {
		return "", 0, false
	}
	off := 12
	for {
		if off >= len(msg) {
			return "", 0, false
		}
		l := int(msg[off])
		off++
		if l == 0 {
			break
		}
		if l > 63 || off+l > len(msg) || off+l-12 > 254 {
			return "", 0, false
		}
		off += l
	}
	nameEnd, qEnd := off, off+4
	if qEnd > len(msg) {
		return "", 0, false
	}
	key := append([]byte(nil), msg[12:qEnd]...)
	for i := 0; i < nameEnd-12; i++ {
		if key[i] >= 'A' && key[i] <= 'Z' {
			key[i] += 'a' - 'A'
		}
	}
	return string(key), qEnd, true
}

func socksDNSSkipName(msg []byte, off int) (int, bool) {
	for off < len(msg) {
		l := int(msg[off])
		switch {
		case l == 0:
			return off + 1, true
		case l&0xc0 == 0xc0:
			return off + 2, off+2 <= len(msg)
		case l > 63:
			return 0, false
		}
		off += 1 + l
	}
	return 0, false
}

func socksDNSWalkTTLs(msg []byte, off int, visit func(answer bool, ttlOff int)) bool {
	answers := int(binary.BigEndian.Uint16(msg[6:8]))
	total := answers + int(binary.BigEndian.Uint16(msg[8:10])) + int(binary.BigEndian.Uint16(msg[10:12]))
	for i := 0; i < total; i++ {
		fixed, ok := socksDNSSkipName(msg, off)
		if !ok || fixed+10 > len(msg) {
			return false
		}
		next := fixed + 10 + int(binary.BigEndian.Uint16(msg[fixed+8:fixed+10]))
		if next > len(msg) {
			return false
		}
		if binary.BigEndian.Uint16(msg[fixed:fixed+2]) != 41 {
			visit(i < answers, fixed+4)
		}
		off = next
	}
	return true
}

func adaptDNSResponse(wire, query []byte, qEnd int, age uint32) []byte {
	if qEnd < 12 || len(wire) < qEnd || len(query) < qEnd {
		return buildDNSServfail(query)
	}
	resp := append([]byte(nil), wire...)
	copy(resp[0:2], query[0:2])
	resp[2] = (resp[2] &^ 0x01) | (query[2] & 0x01)
	copy(resp[12:qEnd], query[12:qEnd])
	if age > 0 {
		socksDNSWalkTTLs(resp, qEnd, func(_ bool, ttlOff int) {
			field := resp[ttlOff : ttlOff+4]
			ttl := binary.BigEndian.Uint32(field)
			binary.BigEndian.PutUint32(field, ttl-min(ttl, age))
		})
	}
	return resp
}

func buildDNSServfail(query []byte) []byte {
	if len(query) < 12 {
		return nil
	}
	end := 12
	_, qEnd, ok := socksDNSQuestionKey(query)
	if ok {
		end = qEnd
	}
	resp := make([]byte, end)
	copy(resp[0:2], query[0:2])
	resp[2] = 0x80 | (query[2] & 0x79)
	resp[3] = 0x82 | (query[3] & 0x10)
	if ok {
		resp[5] = 1
		copy(resp[12:], query[12:qEnd])
	}
	return resp
}

func socksICMPChecksum(sum uint32, data []byte) uint16 {
	for len(data) >= 2 {
		sum += uint32(data[0])<<8 | uint32(data[1])
		data = data[2:]
	}
	if len(data) == 1 {
		sum += uint32(data[0]) << 8
	}
	for sum>>16 != 0 {
		sum = (sum & 0xffff) + (sum >> 16)
	}
	return ^uint16(sum)
}

func buildUDPPortUnreachable(pkt []byte) ([]byte, bool) {
	if len(pkt) < 1 {
		return nil, false
	}
	switch pkt[0] >> 4 {
	case 4:
		return buildUDPUnreachableV4(pkt)
	case 6:
		return buildUDPUnreachableV6(pkt)
	}
	return nil, false
}

func buildUDPUnreachableV4(pkt []byte) ([]byte, bool) {
	if len(pkt) < 20 || pkt[9] != 17 {
		return nil, false
	}
	ihl := int(pkt[0]&0x0f) * 4
	if ihl < 20 || len(pkt) < ihl+8 {
		return nil, true
	}
	if binary.BigEndian.Uint16(pkt[6:8])&0x1fff != 0 {
		return nil, true
	}
	if pkt[12] == 0 || pkt[12] >= 224 || pkt[16] == 0 || pkt[16] >= 224 {
		return nil, true
	}

	quote := pkt[:min(len(pkt), 576-28)]
	resp := make([]byte, 28+len(quote))
	resp[0] = 0x45
	binary.BigEndian.PutUint16(resp[2:4], uint16(len(resp)))
	resp[8] = 64
	resp[9] = 1
	copy(resp[12:16], pkt[16:20])
	copy(resp[16:20], pkt[12:16])
	binary.BigEndian.PutUint16(resp[10:12], socksICMPChecksum(0, resp[:20]))
	resp[20] = 3
	resp[21] = 3
	copy(resp[28:], quote)
	binary.BigEndian.PutUint16(resp[22:24], socksICMPChecksum(0, resp[20:]))
	return resp, true
}

func buildUDPUnreachableV6(pkt []byte) ([]byte, bool) {
	if len(pkt) < 40 {
		return nil, false
	}
	next, off := pkt[6], 40
	for next != 17 {
		if len(pkt) < off+8 {
			return nil, false
		}
		switch next {
		case 0, 43, 60:
			next, off = pkt[off], off+(int(pkt[off+1])+1)*8
		case 44:
			if binary.BigEndian.Uint16(pkt[off+2:off+4])&0xfff8 != 0 {
				return nil, pkt[off] == 17
			}
			next, off = pkt[off], off+8
		default:
			return nil, false
		}
	}
	if len(pkt) < off+8 {
		return nil, true
	}
	src, dst := pkt[8:24], pkt[24:40]
	if src[0] == 0xff || dst[0] == 0xff || net.IP(src).IsUnspecified() {
		return nil, true
	}

	quote := pkt[:min(len(pkt), 1280-48)]
	icmpLen := 8 + len(quote)
	resp := make([]byte, 40+icmpLen)
	resp[0] = 0x60
	binary.BigEndian.PutUint16(resp[4:6], uint16(icmpLen))
	resp[6] = 58
	resp[7] = 64
	copy(resp[8:24], dst)
	copy(resp[24:40], src)
	resp[40] = 1
	resp[41] = 4
	copy(resp[48:], quote)

	pseudo := uint32(icmpLen) + 58
	for i := 8; i < 40; i += 2 {
		pseudo += uint32(binary.BigEndian.Uint16(resp[i : i+2]))
	}
	binary.BigEndian.PutUint16(resp[42:44], socksICMPChecksum(pseudo, resp[40:]))
	return resp, true
}
