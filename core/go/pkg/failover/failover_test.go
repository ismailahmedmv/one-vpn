package failover

import (
	"context"
	"errors"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

type mockAdapter struct {
	info      AdapterInfo
	failOn    map[config.Protocol]error
	stopCount atomic.Int32
}

func (m *mockAdapter) Info() AdapterInfo { return m.info }

func (m *mockAdapter) Supports(proto config.Protocol) bool {
	for _, p := range m.info.Protocols {
		if p == proto {
			return true
		}
	}
	return false
}

func (m *mockAdapter) Start(_ context.Context, cfg config.TunnelConfig, proto config.Protocol) (*Session, error) {
	if err, bad := m.failOn[proto]; bad && err != nil {
		return nil, err
	}
	return &Session{
		Protocol:       proto,
		AdapterName:    m.info.Name,
		AdapterLicense: m.info.License,
		Simulated:      false,
		StartedAt:      time.Now().UTC(),
		TrafficPadding: cfg.EffectiveTrafficPadding(),
		MultiHop:       cfg.EffectiveMultiHop(),
	}, nil
}

func (m *mockAdapter) Stop(_ context.Context) error {
	m.stopCount.Add(1)
	return nil
}

func (m *mockAdapter) DialContext(_ context.Context, _, _ string) (net.Conn, error) {
	return nil, errors.New("mock dialer")
}

func TestFailoverOrdersMatchMobileParity(t *testing.T) {
	mask := FailoverOrder(config.ProfileFullMask)
	if len(mask) < 3 || mask[0] != config.ProtocolMASQUE || mask[1] != config.ProtocolTorWebTunnel || mask[2] != config.ProtocolTorSnowflake {
		t.Fatalf("unexpected Full Mask ladder: %v", mask)
	}

	speed := FailoverOrder(config.ProfileFullSpeed)
	if len(speed) < 2 || speed[0] != config.ProtocolMASQUE || speed[1] != config.ProtocolWireGuard {
		t.Fatalf("unexpected Full Speed ladder: %v", speed)
	}

	override := LadderForRoute(config.ProfileFullMask, config.ProtocolHysteria2, []config.Protocol{config.ProtocolMASQUE})
	if len(override) != 1 || override[0] != config.ProtocolHysteria2 {
		t.Fatalf("expected explicit preferred protocol override, got %v", override)
	}
}

func TestRegistryRejectsGPLLicense(t *testing.T) {
	reg := NewRegistry()
	gplAdapter := &mockAdapter{
		info: AdapterInfo{
			Name:      "disallowed-gpl",
			License:   "GPL-3.0",
			Protocols: []config.Protocol{config.ProtocolMASQUE},
			Available: true,
		},
	}
	if err := reg.Register(gplAdapter); !errors.Is(err, ErrLicenseDisallowed) {
		t.Fatalf("expected ErrLicenseDisallowed, got %v", err)
	}

	mitAdapter := &mockAdapter{
		info: AdapterInfo{
			Name:      "usque",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolMASQUE},
			Available: true,
		},
	}
	if err := reg.Register(mitAdapter); err != nil {
		t.Fatalf("expected MIT adapter accepted, got %v", err)
	}
}

func TestControllerFailoverAndReplayLastKnownGood(t *testing.T) {
	reg := NewRegistry()
	usque := &mockAdapter{
		info: AdapterInfo{
			Name:      "usque",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolMASQUE},
			Available: true,
		},
		failOn: map[config.Protocol]error{
			config.ProtocolMASQUE: errors.New("udp handshake blocked"),
		},
	}
	ipt := &mockAdapter{
		info: AdapterInfo{
			Name:      "iptproxy",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolTorWebTunnel, config.ProtocolTorSnowflake},
			Available: true,
		},
	}
	if err := reg.Register(usque); err != nil {
		t.Fatal(err)
	}
	if err := reg.Register(ipt); err != nil {
		t.Fatal(err)
	}

	ctrl := NewController(reg)
	cfg := config.Default()
	cfg.RoutingProfile = config.ProfileFullMask
	cfg.MultiHop.Enabled = true

	sess, attempts, err := ctrl.Connect(context.Background(), cfg, []config.Protocol{
		config.ProtocolMASQUE,
		config.ProtocolTorWebTunnel,
		config.ProtocolTorSnowflake,
	})
	if err != nil {
		t.Fatalf("Connect failed: %v", err)
	}
	if len(attempts) != 2 {
		t.Fatalf("expected 2 failover attempts, got %d: %+v", len(attempts), attempts)
	}
	if sess.Protocol != config.ProtocolTorWebTunnel || sess.AdapterName != "iptproxy" {
		t.Fatalf("expected tor-webtunnel via iptproxy, got %+v", sess)
	}
	if !sess.TrafficPadding || !sess.MultiHop {
		t.Fatalf("expected TrafficPadding=true and MultiHop=true in Full Mask, got %+v", sess)
	}

	// Second connect with ReplayLastKnownGood should promote tor-webtunnel to attempt #1
	// and cleanly stop the previous session first.
	sess2, attempts2, err := ctrl.Connect(context.Background(), cfg, []config.Protocol{
		config.ProtocolMASQUE,
		config.ProtocolTorWebTunnel,
		config.ProtocolTorSnowflake,
	})
	if err != nil {
		t.Fatalf("second Connect failed: %v", err)
	}
	if len(attempts2) != 1 || sess2.Protocol != config.ProtocolTorWebTunnel {
		t.Fatalf("expected last-known-good replay on attempt 1, got %d attempts (%+v)", len(attempts2), sess2)
	}
	if ipt.stopCount.Load() != 1 {
		t.Fatalf("expected previous active adapter stopped once, got %d", ipt.stopCount.Load())
	}

	if err := ctrl.Disconnect(context.Background()); err != nil {
		t.Fatalf("Disconnect failed: %v", err)
	}
	if ctrl.ActiveSession() != nil {
		t.Fatal("expected nil ActiveSession after Disconnect")
	}
}
