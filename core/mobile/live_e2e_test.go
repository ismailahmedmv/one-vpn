//go:build livevpn

package onevpncore

import (
	"io"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

type blockingMockBridge struct {
	done chan struct{}
	once sync.Once
}

func newBlockingMockBridge() *blockingMockBridge {
	return &blockingMockBridge{done: make(chan struct{})}
}

func (b *blockingMockBridge) ReadPacket() ([]byte, error) {
	<-b.done
	return nil, io.EOF
}

func (b *blockingMockBridge) WritePacket(_ []byte) error {
	return nil
}

func (b *blockingMockBridge) Close() {
	b.once.Do(func() { close(b.done) })
}

func TestLiveWarpRegistrationAndMasque(t *testing.T) {
	if os.Getenv("ONEVPN_ACCEPT_CLOUDFLARE_TERMS") != "true" {
		t.Skip("Registers a device, which accepts Cloudflare's terms: set ONEVPN_ACCEPT_CLOUDFLARE_TERMS=true if you do")
	}
	cfgPath := filepath.Join(t.TempDir(), "usque-config.json")
	info, err := EnsureRegistered(cfgPath, "One VPN CI E2E", true)
	if err != nil {
		t.Fatalf("EnsureRegistered failed: %v", err)
	}
	if info.IPv4 == "" {
		t.Fatal("expected non-empty IPv4 from WARP registration")
	}
	if info.EndpointV4 == "" {
		t.Fatal("expected non-empty EndpointV4 from WARP registration")
	}
	if info.EndpointH2V4 == "" {
		t.Fatal("expected non-empty EndpointH2V4 from WARP registration")
	}
	t.Logf("WARP registered: ipv4=%s endpointV4=%s endpointH2V4=%s", info.IPv4, info.EndpointV4, info.EndpointH2V4)

	// Full Speed (QUIC / UDP, PQ enabled)
	speedBridge := newBlockingMockBridge()
	speedTunnel, err := StartMasqueBridgeEx(cfgPath, speedBridge, false, true, false, false, false, 1280)
	if err != nil {
		speedBridge.Close()
		t.Fatalf("StartMasqueBridgeEx (Full Speed) failed: %v", err)
	}
	time.Sleep(2 * time.Second)
	if !speedTunnel.IsRunning() {
		speedBridge.Close()
		speedTunnel.Stop()
		t.Fatal("Full Speed MASQUE tunnel stopped unexpectedly within 2s")
	}
	speedBridge.Close()
	speedTunnel.Stop()

	// Full Mask (HTTP/2, PQ + traffic padding + ad/tracker DNS filters)
	maskBridge := newBlockingMockBridge()
	maskTunnel, err := StartMasqueBridgeEx(cfgPath, maskBridge, true, true, true, true, true, 1280)
	if err != nil {
		maskBridge.Close()
		t.Fatalf("StartMasqueBridgeEx (Full Mask) failed: %v", err)
	}
	time.Sleep(2 * time.Second)
	if !maskTunnel.IsRunning() {
		maskBridge.Close()
		maskTunnel.Stop()
		t.Fatal("Full Mask MASQUE tunnel stopped unexpectedly within 2s")
	}
	maskBridge.Close()
	maskTunnel.Stop()
}
