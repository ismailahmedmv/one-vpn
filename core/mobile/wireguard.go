package onevpncore

import (
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/Diniboy1123/usque/api"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun"
)

// WireGuardInfo holds non-secret tunnel parameters parsed from a standard
// WireGuard .conf file (or QR payload) for OS interface configuration.
type WireGuardInfo struct {
	IPv4         string
	IPv6         string
	DNS          string
	EndpointHost string
	MTU          int
}

// WireGuardTunnel manages a running MIT-licensed wireguard-go device.
type WireGuardTunnel struct {
	dev     *device.Device
	wgTun   *bridgeWgTun
	closer  io.Closer
	padder  io.Closer
	running atomic.Bool
	once    sync.Once
}

type parsedWireGuard struct {
	info WireGuardInfo
	uapi string
}

// ParseWireGuardConfig validates a WireGuard .conf string and returns
// non-secret interface parameters needed by Android VpnService or iOS NEPacketTunnelProvider.
func ParseWireGuardConfig(rawConf string) (*WireGuardInfo, error) {
	parsed, err := parseWireGuardInternal(rawConf)
	if err != nil {
		return nil, err
	}
	info := parsed.info
	return &info, nil
}

// StartWireGuardFd starts a wireguard-go session bound to an Android TUN file descriptor.
// The caller should pass a duplicated fd detached for ownership by Go.
func StartWireGuardFd(rawConf string, tunFd int) (*WireGuardTunnel, error) {
	return StartWireGuardFdEx(rawConf, tunFd, false, false, false)
}

// StartWireGuardFdEx starts a wireguard-go session bound to an Android TUN file descriptor
// with optional traffic padding and full-tunnel DNS ad/tracker filtering.
func StartWireGuardFdEx(
	rawConf string,
	tunFd int,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
) (*WireGuardTunnel, error) {
	if tunFd < 0 {
		return nil, errors.New("invalid TUN file descriptor")
	}
	f := os.NewFile(uintptr(tunFd), "onevpn-wg-tun")
	if f == nil {
		return nil, errors.New("unable to wrap TUN file descriptor")
	}
	t, err := startWireGuard(rawConf, &fdTunnelDevice{file: f}, f, trafficPadding, blockAds, blockTrackers)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	return t, nil
}

// StartWireGuardBridge starts a wireguard-go session bound to a platform PacketBridge
// (such as iOS NEPacketTunnelFlow).
func StartWireGuardBridge(rawConf string, bridge PacketBridge) (*WireGuardTunnel, error) {
	return StartWireGuardBridgeEx(rawConf, bridge, false, false, false)
}

// StartWireGuardBridgeEx starts a wireguard-go session bound to a platform PacketBridge
// with optional traffic padding and full-tunnel DNS ad/tracker filtering.
func StartWireGuardBridgeEx(
	rawConf string,
	bridge PacketBridge,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
) (*WireGuardTunnel, error) {
	if bridge == nil {
		return nil, errors.New("PacketBridge is required")
	}
	return startWireGuard(rawConf, &bridgeTunnelDevice{bridge: bridge}, nil, trafficPadding, blockAds, blockTrackers)
}

// Stop shuts down the wireguard-go device and closes the owned TUN descriptor (if any).
func (t *WireGuardTunnel) Stop() {
	if t == nil {
		return
	}
	t.once.Do(func() {
		t.running.Store(false)
		if t.padder != nil {
			_ = t.padder.Close()
		}
		if t.dev != nil {
			t.dev.Close()
		}
		if t.wgTun != nil {
			_ = t.wgTun.Close()
		}
		if t.closer != nil {
			_ = t.closer.Close()
		}
	})
}

// IsRunning reports whether the wireguard-go session is active.
func (t *WireGuardTunnel) IsRunning() bool {
	if t == nil {
		return false
	}
	return t.running.Load()
}

func startWireGuard(
	rawConf string,
	inner api.TunnelDevice,
	closer io.Closer,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
) (*WireGuardTunnel, error) {
	parsed, err := parseWireGuardInternal(rawConf)
	if err != nil {
		return nil, err
	}
	wrapped := inner
	if blockAds || blockTrackers {
		wrapped = newFilteringTunnelDevice(wrapped, blockAds, blockTrackers)
	}
	var padder io.Closer
	if trafficPadding {
		if srcV4, ok := parseIPv4OrDefault(parsed.info.IPv4); ok {
			pd := newPaddedTunnelDevice(wrapped, srcV4)
			wrapped = pd
			padder = pd
		}
	}
	wgTun := newBridgeWgTun(wrapped, parsed.info.MTU)
	logger := device.NewLogger(device.LogLevelError, "onevpn-wg ")
	dev := device.NewDevice(wgTun, conn.NewDefaultBind(), logger)
	if err := dev.IpcSet(parsed.uapi); err != nil {
		if padder != nil {
			_ = padder.Close()
		}
		dev.Close()
		_ = wgTun.Close()
		return nil, fmt.Errorf("configure wireguard-go IPC: %w", err)
	}
	if err := dev.Up(); err != nil {
		if padder != nil {
			_ = padder.Close()
		}
		dev.Close()
		_ = wgTun.Close()
		return nil, fmt.Errorf("bring up wireguard-go device: %w", err)
	}

	tunnel := &WireGuardTunnel{
		dev:    dev,
		wgTun:  wgTun,
		closer: closer,
		padder: padder,
	}
	tunnel.running.Store(true)
	return tunnel, nil
}

func parseWireGuardInternal(rawConf string) (*parsedWireGuard, error) {
	type peerBlock struct {
		publicKey           string
		presharedKey        string
		endpoint            string
		allowedIPs          []string
		persistentKeepalive string
	}

	var section string
	var privateKey string
	var addresses []string
	var dnsServers []string
	mtu := defaultMTU
	var peers []peerBlock
	var currentPeer *peerBlock

	for _, rawLine := range strings.Split(rawConf, "\n") {
		line := strings.TrimSpace(rawLine)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			name := strings.ToLower(strings.TrimSpace(line[1 : len(line)-1]))
			switch name {
			case "interface":
				section = "interface"
				currentPeer = nil
			case "peer":
				section = "peer"
				peers = append(peers, peerBlock{})
				currentPeer = &peers[len(peers)-1]
			default:
				section = ""
				currentPeer = nil
			}
			continue
		}

		eq := strings.IndexByte(line, '=')
		if eq <= 0 {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(line[:eq]))
		val := strings.TrimSpace(line[eq+1:])
		if val == "" {
			continue
		}

		switch section {
		case "interface":
			switch key {
			case "privatekey":
				privateKey = val
			case "address":
				for _, part := range strings.Split(val, ",") {
					if p := strings.TrimSpace(part); p != "" {
						addresses = append(addresses, p)
					}
				}
			case "dns":
				for _, part := range strings.Split(val, ",") {
					if p := strings.TrimSpace(part); p != "" {
						dnsServers = append(dnsServers, p)
					}
				}
			case "mtu":
				if parsed, err := strconv.Atoi(val); err == nil && parsed >= 1280 && parsed <= 1500 {
					mtu = parsed
				}
			}
		case "peer":
			if currentPeer == nil {
				continue
			}
			switch key {
			case "publickey":
				currentPeer.publicKey = val
			case "presharedkey":
				currentPeer.presharedKey = val
			case "endpoint":
				currentPeer.endpoint = val
			case "allowedips":
				for _, part := range strings.Split(val, ",") {
					if p := strings.TrimSpace(part); p != "" {
						currentPeer.allowedIPs = append(currentPeer.allowedIPs, p)
					}
				}
			case "persistentkeepalive":
				currentPeer.persistentKeepalive = val
			}
		}
	}

	if privateKey == "" {
		return nil, errors.New("WireGuard config missing [Interface] PrivateKey")
	}
	privHex, err := wgKeyBase64ToHex(privateKey)
	if err != nil {
		return nil, fmt.Errorf("invalid PrivateKey: %w", err)
	}
	if len(peers) == 0 {
		return nil, errors.New("WireGuard config missing [Peer] section")
	}

	var ipv4, ipv6 string
	for _, addr := range addresses {
		host := strings.TrimSpace(strings.Split(addr, "/")[0])
		if strings.Contains(host, ":") {
			if ipv6 == "" {
				ipv6 = host
			}
		} else if host != "" {
			if ipv4 == "" {
				ipv4 = host
			}
		}
	}
	if ipv4 == "" {
		ipv4 = "10.8.0.2"
	}

	var uapi strings.Builder
	uapi.WriteString("private_key=")
	uapi.WriteString(privHex)
	uapi.WriteByte('\n')
	uapi.WriteString("replace_peers=true\n")

	var firstEndpointHost string
	for i, p := range peers {
		if p.publicKey == "" {
			return nil, fmt.Errorf("peer %d missing PublicKey", i+1)
		}
		pubHex, err := wgKeyBase64ToHex(p.publicKey)
		if err != nil {
			return nil, fmt.Errorf("peer %d invalid PublicKey: %w", i+1, err)
		}
		uapi.WriteString("public_key=")
		uapi.WriteString(pubHex)
		uapi.WriteByte('\n')

		if p.presharedKey != "" {
			pskHex, err := wgKeyBase64ToHex(p.presharedKey)
			if err != nil {
				return nil, fmt.Errorf("peer %d invalid PresharedKey: %w", i+1, err)
			}
			uapi.WriteString("preshared_key=")
			uapi.WriteString(pskHex)
			uapi.WriteByte('\n')
		}

		if p.endpoint != "" {
			uapi.WriteString("endpoint=")
			uapi.WriteString(p.endpoint)
			uapi.WriteByte('\n')
			if firstEndpointHost == "" {
				firstEndpointHost = stripEndpointPort(p.endpoint)
			}
		}

		if len(p.allowedIPs) > 0 {
			uapi.WriteString("replace_allowed_ips=true\n")
			for _, cidr := range p.allowedIPs {
				uapi.WriteString("allowed_ip=")
				uapi.WriteString(cidr)
				uapi.WriteByte('\n')
			}
		} else {
			uapi.WriteString("replace_allowed_ips=true\n")
			uapi.WriteString("allowed_ip=0.0.0.0/0\n")
			uapi.WriteString("allowed_ip=::/0\n")
		}

		if p.persistentKeepalive != "" {
			if ka, err := strconv.Atoi(p.persistentKeepalive); err == nil && ka >= 0 {
				uapi.WriteString("persistent_keepalive_interval=")
				uapi.WriteString(strconv.Itoa(ka))
				uapi.WriteByte('\n')
			}
		}
	}

	firstDNS := ""
	if len(dnsServers) > 0 {
		firstDNS = dnsServers[0]
	}

	return &parsedWireGuard{
		info: WireGuardInfo{
			IPv4:         ipv4,
			IPv6:         ipv6,
			DNS:          firstDNS,
			EndpointHost: firstEndpointHost,
			MTU:          mtu,
		},
		uapi: uapi.String(),
	}, nil
}

func wgKeyBase64ToHex(b64 string) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(b64))
	if err != nil {
		return "", err
	}
	if len(raw) != 32 {
		return "", fmt.Errorf("expected 32-byte key, got %d bytes", len(raw))
	}
	return hex.EncodeToString(raw), nil
}

type bridgeWgTun struct {
	inner  api.TunnelDevice
	mtu    int
	events chan tun.Event
	closed atomic.Bool
	once   sync.Once
}

func newBridgeWgTun(inner api.TunnelDevice, mtu int) *bridgeWgTun {
	ev := make(chan tun.Event, 1)
	ev <- tun.EventUp
	return &bridgeWgTun{
		inner:  inner,
		mtu:    mtu,
		events: ev,
	}
}

func (t *bridgeWgTun) File() *os.File { return nil }

func (t *bridgeWgTun) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	if t.closed.Load() {
		return 0, os.ErrClosed
	}
	if len(bufs) == 0 || len(sizes) == 0 {
		return 0, nil
	}
	n, err := t.inner.ReadPacket(bufs[0][offset:])
	if err != nil {
		return 0, err
	}
	sizes[0] = n
	return 1, nil
}

func (t *bridgeWgTun) Write(bufs [][]byte, offset int) (int, error) {
	if t.closed.Load() {
		return 0, os.ErrClosed
	}
	written := 0
	for _, buf := range bufs {
		if offset >= len(buf) {
			continue
		}
		if err := t.inner.WritePacket(buf[offset:]); err != nil {
			return written, err
		}
		written++
	}
	return written, nil
}

func (t *bridgeWgTun) MTU() (int, error) { return t.mtu, nil }

func (t *bridgeWgTun) Name() (string, error) { return "onevpn-wg", nil }

func (t *bridgeWgTun) Events() <-chan tun.Event { return t.events }

func (t *bridgeWgTun) Close() error {
	t.once.Do(func() {
		t.closed.Store(true)
		close(t.events)
	})
	return nil
}

func (t *bridgeWgTun) BatchSize() int { return 1 }
