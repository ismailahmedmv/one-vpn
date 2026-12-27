package onevpncore

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"math/big"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/Diniboy1123/usque/api"
	"github.com/Diniboy1123/usque/config"
)

const (
	masqueSNI         = "consumer-masque.cloudflareclient.com"
	defaultConnectPort = 443
	defaultMTU        = 1280
)

// PacketBridge connects iOS NEPacketTunnelFlow (or another platform flow)
// to the Go MASQUE tunnel loop via gomobile.
type PacketBridge interface {
	ReadPacket() ([]byte, error)
	WritePacket(pkt []byte) error
}

// TunnelInfo holds non-secret connection parameters returned after registration.
type TunnelInfo struct {
	IPv4         string
	IPv6         string
	EndpointV4   string
	EndpointH2V4 string
}

// MasqueTunnel manages a running Cloudflare WARP MASQUE session.
type MasqueTunnel struct {
	cancel  context.CancelFunc
	running atomic.Bool
	closer  io.Closer
	padder  io.Closer
	once    sync.Once
}

var configMu sync.Mutex

var errTermsNotAccepted = errors.New("open One VPN and connect from there to accept Cloudflare's terms first")

// EnsureRegistered loads an existing usque config JSON or registers a free
// Cloudflare WARP device key and saves it with mode 0600.
//
// Registering accepts Cloudflare's terms, so termsAccepted must be true only
// when the user has read and accepted them. A registered device needs no answer.
func EnsureRegistered(configPath string, deviceName string, termsAccepted bool) (*TunnelInfo, error) {
	if strings.TrimSpace(configPath) == "" {
		return nil, errors.New("configPath is required")
	}
	if strings.TrimSpace(deviceName) == "" {
		deviceName = "One VPN"
	}
	ensureAndroidNetReady()

	configMu.Lock()
	defer configMu.Unlock()

	if _, err := os.Stat(configPath); err == nil {
		if err := config.LoadConfig(configPath); err == nil &&
			config.AppConfig.PrivateKey != "" &&
			config.AppConfig.EndpointPubKey != "" &&
			config.AppConfig.IPv4 != "" {
			return currentTunnelInfo(), nil
		}
	}

	if !termsAccepted {
		return nil, errTermsNotAccepted
	}

	privKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, fmt.Errorf("generate P-256 keypair: %w", err)
	}
	privDER, err := x509.MarshalECPrivateKey(privKey)
	if err != nil {
		return nil, fmt.Errorf("marshal EC private key: %w", err)
	}
	pubDER, err := x509.MarshalPKIXPublicKey(&privKey.PublicKey)
	if err != nil {
		return nil, fmt.Errorf("marshal EC public key: %w", err)
	}

	accountData, err := api.Register("Android", "en_US", "", termsAccepted)
	if err != nil {
		return nil, fmt.Errorf("register WARP device: %w", err)
	}
	enrolled, err := api.EnrollKey(accountData.ID, accountData.Token, pubDER, deviceName)
	if err != nil {
		return nil, fmt.Errorf("enroll device key: %w", err)
	}
	if len(enrolled.Config.Peers) == 0 {
		return nil, errors.New("WARP enrollment returned no peers")
	}

	peer := enrolled.Config.Peers[0]
	endpointV4 := stripEndpointPort(peer.Endpoint.V4)
	endpointV6 := stripEndpointPort(peer.Endpoint.V6)
	if endpointV4 == "" {
		endpointV4 = config.DefaultEndpointH2V4
	}

	config.AppConfig = config.Config{
		PrivateKey:     base64.StdEncoding.EncodeToString(privDER),
		EndpointV4:     endpointV4,
		EndpointV6:     endpointV6,
		EndpointH2V4:   config.DefaultEndpointH2V4,
		EndpointH2V6:   config.DefaultEndpointH2V6,
		EndpointPubKey: peer.PublicKey,
		ID:             enrolled.ID,
		AccessToken:    accountData.Token,
		IPv4:           enrolled.Config.Interface.Addresses.V4,
		IPv6:           enrolled.Config.Interface.Addresses.V6,
	}

	if err := config.AppConfig.SaveConfig(configPath); err != nil {
		return nil, fmt.Errorf("save WARP config: %w", err)
	}
	return currentTunnelInfo(), nil
}

// StartMasqueFd starts a MASQUE tunnel bound to an Android TUN file descriptor.
// The caller should pass a duplicated fd detached for ownership by Go.
func StartMasqueFd(configPath string, tunFd int, useHTTP2 bool, postQuantum bool, mtu int) (*MasqueTunnel, error) {
	return StartMasqueFdEx(configPath, tunFd, useHTTP2, postQuantum, false, false, false, mtu)
}

// StartMasqueFdEx starts a MASQUE tunnel bound to an Android TUN file descriptor
// with optional traffic padding and full-tunnel DNS ad/tracker filtering.
func StartMasqueFdEx(
	configPath string,
	tunFd int,
	useHTTP2 bool,
	postQuantum bool,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*MasqueTunnel, error) {
	if tunFd < 0 {
		return nil, errors.New("invalid TUN file descriptor")
	}
	f := os.NewFile(uintptr(tunFd), "onevpn-tun")
	if f == nil {
		return nil, errors.New("unable to wrap TUN file descriptor")
	}
	dev := &fdTunnelDevice{file: f}
	t, err := startMasque(configPath, dev, f, useHTTP2, postQuantum, trafficPadding, blockAds, blockTrackers, mtu)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	return t, nil
}

// StartMasqueBridge starts a MASQUE tunnel bound to a platform PacketBridge
// (such as iOS NEPacketTunnelFlow).
func StartMasqueBridge(configPath string, bridge PacketBridge, useHTTP2 bool, postQuantum bool, mtu int) (*MasqueTunnel, error) {
	return StartMasqueBridgeEx(configPath, bridge, useHTTP2, postQuantum, false, false, false, mtu)
}

// StartMasqueBridgeEx starts a MASQUE tunnel bound to a platform PacketBridge
// with optional traffic padding and full-tunnel DNS ad/tracker filtering.
func StartMasqueBridgeEx(
	configPath string,
	bridge PacketBridge,
	useHTTP2 bool,
	postQuantum bool,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*MasqueTunnel, error) {
	if bridge == nil {
		return nil, errors.New("PacketBridge is required")
	}
	dev := &bridgeTunnelDevice{bridge: bridge}
	return startMasque(configPath, dev, nil, useHTTP2, postQuantum, trafficPadding, blockAds, blockTrackers, mtu)
}

// Stop cancels the tunnel loop and closes the owned TUN descriptor (if any).
func (t *MasqueTunnel) Stop() {
	if t == nil {
		return
	}
	t.once.Do(func() {
		t.running.Store(false)
		if t.padder != nil {
			_ = t.padder.Close()
		}
		if t.cancel != nil {
			t.cancel()
		}
		if t.closer != nil {
			_ = t.closer.Close()
		}
	})
}

// IsRunning reports whether the MASQUE tunnel maintenance loop is active.
func (t *MasqueTunnel) IsRunning() bool {
	if t == nil {
		return false
	}
	return t.running.Load()
}

func startMasque(
	configPath string,
	dev api.TunnelDevice,
	closer io.Closer,
	useHTTP2 bool,
	postQuantum bool,
	trafficPadding bool,
	blockAds bool,
	blockTrackers bool,
	mtu int,
) (*MasqueTunnel, error) {
	if mtu < 1280 || mtu > 1500 {
		mtu = defaultMTU
	}

	configMu.Lock()
	if err := config.LoadConfig(configPath); err != nil {
		configMu.Unlock()
		return nil, fmt.Errorf("load WARP config: %w", err)
	}
	cfgCopy := config.AppConfig
	configMu.Unlock()

	privKey, err := cfgCopy.GetEcPrivateKey()
	if err != nil {
		return nil, err
	}
	peerPubKey, err := cfgCopy.GetEcEndpointPublicKey()
	if err != nil {
		return nil, err
	}
	cert, err := generateSelfSignedCert(privKey)
	if err != nil {
		return nil, fmt.Errorf("generate client cert: %w", err)
	}

	configMu.Lock()
	if cfgCopy.EndpointH2V4 == "" {
		cfgCopy.EndpointH2V4 = config.DefaultEndpointH2V4
	}
	config.AppConfig = cfgCopy
	endpoint, epErr := config.SelectEndpointFromConfig(useHTTP2, false, defaultConnectPort)
	h2Endpoint, h2Err := config.SelectEndpointFromConfig(true, false, defaultConnectPort)
	api.RequirePQ = postQuantum
	configMu.Unlock()
	if epErr != nil {
		return nil, epErr
	}

	tlsConfig, err := api.PrepareTlsConfig(privKey, peerPubKey, cert, masqueSNI, false)
	if err != nil {
		return nil, fmt.Errorf("prepare TLS config: %w", err)
	}
	h2TLSConfig, err := api.PrepareTlsConfig(privKey, peerPubKey, cert, masqueSNI, false)
	if err != nil {
		return nil, fmt.Errorf("prepare HTTP/2 TLS config: %w", err)
	}

	wrappedDev := dev
	if blockAds || blockTrackers {
		wrappedDev = newFilteringTunnelDevice(wrappedDev, blockAds, blockTrackers)
	}
	var padder io.Closer
	if trafficPadding {
		if srcV4, ok := parseIPv4OrDefault(cfgCopy.IPv4); ok {
			pd := newPaddedTunnelDevice(wrappedDev, srcV4)
			wrappedDev = pd
			padder = pd
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	tunnel := &MasqueTunnel{
		cancel: cancel,
		closer: closer,
		padder: padder,
	}
	tunnel.running.Store(true)

	go func() {
		defer tunnel.running.Store(false)
		maintain := func(runCtx context.Context, device api.TunnelDevice, viaH2 bool) {
			cfg := api.MaintainTunnelConfig{
				TLSConfig:       tlsConfig,
				KeepalivePeriod: 30 * time.Second,
				Endpoint:        endpoint,
				Device:          device,
				MTU:             mtu,
				ReconnectDelay:  1 * time.Second,
				AlwaysReconnect: true,
				UseHTTP2:        viaH2,
			}
			if viaH2 {
				cfg.TLSConfig = h2TLSConfig
				cfg.Endpoint = h2Endpoint
			}
			api.MaintainTunnel(runCtx, cfg)
		}
		if useHTTP2 || h2Err != nil {
			maintain(ctx, wrappedDev, useHTTP2)
			return
		}

		h3Ctx, h3Cancel := context.WithCancel(ctx)
		defer h3Cancel()
		gate := &h3GateDevice{inner: wrappedDev}
		h3Done := make(chan struct{})
		go func() {
			defer close(h3Done)
			maintain(h3Ctx, gate, false)
		}()

		timer := time.NewTimer(10 * time.Second)
		defer timer.Stop()
		select {
		case <-ctx.Done():
			return
		case <-h3Done:
		case <-timer.C:
		}
		if !gate.abandon() {
			<-h3Done
			return
		}
		h3Cancel()
		if ctx.Err() == nil {
			maintain(ctx, wrappedDev, true)
		}
	}()

	return tunnel, nil
}

func currentTunnelInfo() *TunnelInfo {
	h2v4 := config.AppConfig.EndpointH2V4
	if h2v4 == "" {
		h2v4 = config.DefaultEndpointH2V4
	}
	return &TunnelInfo{
		IPv4:         config.AppConfig.IPv4,
		IPv6:         config.AppConfig.IPv6,
		EndpointV4:   config.AppConfig.EndpointV4,
		EndpointH2V4: h2v4,
	}
}

func generateSelfSignedCert(privKey *ecdsa.PrivateKey) ([][]byte, error) {
	now := time.Now()
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		NotBefore:    now.Add(-5 * time.Minute),
		NotAfter:     now.Add(24 * time.Hour),
	}
	cert, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &privKey.PublicKey, privKey)
	if err != nil {
		return nil, err
	}
	return [][]byte{cert}, nil
}

// stripEndpointPort removes ":port" or "[ipv6]:port" suffixes cleanly.
func stripEndpointPort(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if strings.HasPrefix(s, "[") {
		if end := strings.Index(s, "]"); end > 1 {
			return s[1:end]
		}
		return strings.Trim(s, "[]")
	}
	if idx := strings.LastIndex(s, ":"); idx > 0 && !strings.Contains(s[:idx], ":") {
		return s[:idx]
	}
	return s
}

type fdTunnelDevice struct {
	file *os.File
}

func (d *fdTunnelDevice) ReadPacket(buf []byte) (int, error) {
	return d.file.Read(buf)
}

func (d *fdTunnelDevice) WritePacket(pkt []byte) error {
	_, err := d.file.Write(pkt)
	return err
}

type bridgeTunnelDevice struct {
	bridge PacketBridge
}

func (d *bridgeTunnelDevice) ReadPacket(buf []byte) (int, error) {
	pkt, err := d.bridge.ReadPacket()
	if err != nil {
		return 0, err
	}
	if len(pkt) == 0 {
		return 0, nil
	}
	n := copy(buf, pkt)
	return n, nil
}

func (d *bridgeTunnelDevice) WritePacket(pkt []byte) error {
	if len(pkt) == 0 {
		return nil
	}
	out := make([]byte, len(pkt))
	copy(out, pkt)
	return d.bridge.WritePacket(out)
}

const (
	h3GatePending int32 = iota
	h3GateConnected
	h3GateAbandoned
)

var errH3Abandoned = errors.New("HTTP/3 attempt abandoned for HTTP/2")

type h3GateDevice struct {
	inner api.TunnelDevice
	state atomic.Int32
}

func (d *h3GateDevice) claim() bool {
	return d.state.CompareAndSwap(h3GatePending, h3GateConnected) ||
		d.state.Load() == h3GateConnected
}

func (d *h3GateDevice) abandon() bool {
	return d.state.CompareAndSwap(h3GatePending, h3GateAbandoned)
}

func (d *h3GateDevice) ReadPacket(buf []byte) (int, error) {
	if !d.claim() {
		return 0, errH3Abandoned
	}
	return d.inner.ReadPacket(buf)
}

func (d *h3GateDevice) WritePacket(pkt []byte) error {
	if !d.claim() {
		return errH3Abandoned
	}
	return d.inner.WritePacket(pkt)
}
