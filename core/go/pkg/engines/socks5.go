package engines

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"time"
)

const (
	socks5Version       byte = 0x05
	socks5AuthNone      byte = 0x00
	socks5CmdConnect    byte = 0x01
	socks5AtypIPv4      byte = 0x01
	socks5AtypDomain    byte = 0x03
	socks5AtypIPv6      byte = 0x04
	defaultDialTimeout       = 10 * time.Second
)

// DialSOCKS5 opens a TCP tunnel through proxyAddr to targetAddr using RFC 1928
// SOCKS5 (no-auth). Domain names are forwarded as ATYP=0x03 so DNS resolution
// stays inside the remote tunnel engine rather than leaking locally.
func DialSOCKS5(ctx context.Context, proxyAddr, targetAddr string) (net.Conn, error) {
	host, portStr, err := net.SplitHostPort(targetAddr)
	if err != nil {
		return nil, fmt.Errorf("invalid target address %q: %w", targetAddr, err)
	}
	port, err := strconv.Atoi(portStr)
	if err != nil || port < 1 || port > 65535 {
		return nil, fmt.Errorf("invalid target port %q", portStr)
	}

	dialer := &net.Dialer{Timeout: defaultDialTimeout}
	conn, err := dialer.DialContext(ctx, "tcp", proxyAddr)
	if err != nil {
		return nil, fmt.Errorf("dial socks5 proxy %s: %w", proxyAddr, err)
	}

	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	} else {
		_ = conn.SetDeadline(time.Now().Add(defaultDialTimeout))
	}
	stopCancel := context.AfterFunc(ctx, func() { _ = conn.Close() })
	defer stopCancel()

	// Greeting: VER=5, NMETHODS=1, METHOD=NO_AUTH (0).
	if _, err := conn.Write([]byte{socks5Version, 0x01, socks5AuthNone}); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 greeting write: %w", err)
	}
	var methodResp [2]byte
	if _, err := io.ReadFull(conn, methodResp[:]); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 greeting read: %w", err)
	}
	if methodResp[0] != socks5Version || methodResp[1] != socks5AuthNone {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 unsupported auth reply: ver=%d method=%d", methodResp[0], methodResp[1])
	}

	// Build CONNECT request.
	cleanHost := strings.TrimSpace(host)
	req := make([]byte, 0, 6+len(cleanHost)+1)
	req = append(req, socks5Version, socks5CmdConnect, 0x00)
	if addr, parseErr := netip.ParseAddr(cleanHost); parseErr == nil {
		if addr.Is4In6() {
			addr = addr.Unmap()
		}
		if addr.Is4() {
			b := addr.As4()
			req = append(req, socks5AtypIPv4, b[0], b[1], b[2], b[3])
		} else {
			b := addr.As16()
			req = append(req, socks5AtypIPv6)
			req = append(req, b[:]...)
		}
	} else {
		if len(cleanHost) == 0 || len(cleanHost) > 255 {
			_ = conn.Close()
			return nil, fmt.Errorf("invalid target domain length: %d", len(cleanHost))
		}
		req = append(req, socks5AtypDomain, byte(len(cleanHost)))
		req = append(req, cleanHost...)
	}
	var portBytes [2]byte
	binary.BigEndian.PutUint16(portBytes[:], uint16(port))
	req = append(req, portBytes[0], portBytes[1])

	if _, err := conn.Write(req); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 connect write: %w", err)
	}

	// Read CONNECT reply header: VER, REP, RSV, ATYP.
	var replyHdr [4]byte
	if _, err := io.ReadFull(conn, replyHdr[:]); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 connect reply read: %w", err)
	}
	if replyHdr[0] != socks5Version {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 invalid reply version: %d", replyHdr[0])
	}
	if replyHdr[1] != 0x00 {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 connect rejected with code 0x%02x", replyHdr[1])
	}

	// Consume bound address + port.
	var skipLen int
	switch replyHdr[3] {
	case socks5AtypIPv4:
		skipLen = 4 + 2
	case socks5AtypIPv6:
		skipLen = 16 + 2
	case socks5AtypDomain:
		var lenBuf [1]byte
		if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
			_ = conn.Close()
			return nil, fmt.Errorf("socks5 reply domain length: %w", err)
		}
		skipLen = int(lenBuf[0]) + 2
	default:
		_ = conn.Close()
		return nil, errors.New("socks5 unknown reply address type")
	}
	if _, err := io.CopyN(io.Discard, conn, int64(skipLen)); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 reply tail: %w", err)
	}

	if err := conn.SetDeadline(time.Time{}); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 clear deadline: %w", err)
	}
	if ctx.Err() != nil {
		_ = conn.Close()
		return nil, ctx.Err()
	}
	return conn, nil
}
