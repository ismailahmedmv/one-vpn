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
				return dialSOCKS5(dialCtx, socksAddr, addr)
			},
			ForceAttemptHTTP2:   false,
			MaxIdleConns:        8,
			IdleConnTimeout:     45 * time.Second,
			TLSHandshakeTimeout: 25 * time.Second,
		},
	}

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
				dnsWire := queryCopy[ipHdrLen+8:]
				go func() {
					respWire, err := resolveDoHOverClient(ctx, dohClient, dnsWire)
					if err != nil || len(respWire) == 0 {
						return
					}
					if replyPkt := buildUDPDNSResponse(queryCopy, respWire); len(replyPkt) > 0 {
						writeSafe(replyPkt)
					}
				}()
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
		reqCtx, cancel := context.WithTimeout(ctx, socksTunDialTimeout)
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

func relayBidirectional(a, b net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	copySide := func(dst, src net.Conn) {
		defer wg.Done()
		_, _ = io.Copy(dst, src)
		if cw, ok := dst.(interface{ CloseWrite() error }); ok {
			_ = cw.CloseWrite()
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
