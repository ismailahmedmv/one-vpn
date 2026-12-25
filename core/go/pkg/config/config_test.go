package config

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestDefaultConfigAndSchemaDefaults(t *testing.T) {
	cfg := Default()
	if err := cfg.Validate(); err != nil {
		t.Fatalf("Default().Validate() failed: %v", err)
	}
	if cfg.Version != 1 {
		t.Fatalf("expected version 1, got %d", cfg.Version)
	}
	if cfg.TunnelMode != TunnelModeFull {
		t.Fatalf("expected full-tunnel, got %q", cfg.TunnelMode)
	}
	if cfg.RoutingProfile != ProfileFullSpeed {
		t.Fatalf("expected full-speed default, got %q", cfg.RoutingProfile)
	}
	if cfg.BlockAds || cfg.BlockTrackers {
		t.Fatal("expected BlockAds and BlockTrackers to default to false")
	}
	if cfg.TrafficPadding {
		t.Fatal("expected TrafficPadding to default to false")
	}
	if cfg.EffectiveTrafficPadding() {
		t.Fatal("expected EffectiveTrafficPadding false in full-speed mode")
	}
	if cfg.EffectiveMultiHop() {
		t.Fatal("expected EffectiveMultiHop false by default")
	}
	if !cfg.KillSwitch || !cfg.PostQuantum || !cfg.Routing.BypassRegionalDirect || !cfg.Routing.BypassLAN {
		t.Fatal("expected core privacy and bypass defaults enabled")
	}
}

func TestEffectiveTrafficPaddingAndMultiHop(t *testing.T) {
	cases := []struct {
		name        string
		tunnelMode  TunnelMode
		profile     RoutingProfile
		padding     bool
		multiHop    bool
		wantPadding bool
		wantHop     bool
	}{
		{
			name:        "full-mask full-tunnel auto-enables padding",
			tunnelMode:  TunnelModeFull,
			profile:     ProfileFullMask,
			padding:     false,
			multiHop:    false,
			wantPadding: true,
			wantHop:     false,
		},
		{
			name:        "full-mask full-tunnel enables multi-hop when toggled",
			tunnelMode:  TunnelModeFull,
			profile:     ProfileFullMask,
			padding:     false,
			multiHop:    true,
			wantPadding: true,
			wantHop:     true,
		},
		{
			name:        "full-speed disables multi-hop even if flag set",
			tunnelMode:  TunnelModeFull,
			profile:     ProfileFullSpeed,
			padding:     false,
			multiHop:    true,
			wantPadding: false,
			wantHop:     false,
		},
		{
			name:        "full-speed honors explicit traffic padding",
			tunnelMode:  TunnelModeFull,
			profile:     ProfileFullSpeed,
			padding:     true,
			multiHop:    true,
			wantPadding: true,
			wantHop:     false,
		},
		{
			name:        "dns-only never auto-enables padding or multi-hop",
			tunnelMode:  TunnelModeDNSOnly,
			profile:     ProfileFullMask,
			padding:     false,
			multiHop:    true,
			wantPadding: false,
			wantHop:     false,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			cfg := Default()
			cfg.TunnelMode = tc.tunnelMode
			cfg.RoutingProfile = tc.profile
			cfg.TrafficPadding = tc.padding
			cfg.MultiHop.Enabled = tc.multiHop

			if got := cfg.EffectiveTrafficPadding(); got != tc.wantPadding {
				t.Fatalf("EffectiveTrafficPadding() = %v, want %v", got, tc.wantPadding)
			}
			if got := cfg.EffectiveMultiHop(); got != tc.wantHop {
				t.Fatalf("EffectiveMultiHop() = %v, want %v", got, tc.wantHop)
			}
		})
	}
}

func TestJSONRoundTripAndValidation(t *testing.T) {
	cfg := Default()
	cfg.RoutingProfile = ProfileFullMask
	cfg.BlockAds = true
	cfg.BlockTrackers = true
	cfg.MultiHop = MultiHopConfig{
		Enabled:       true,
		EntryServerID: "cf-warp-masque",
		ExitServerID:  "tor-webtunnel-cn",
	}

	raw, err := json.Marshal(cfg)
	if err != nil {
		t.Fatalf("json.Marshal failed: %v", err)
	}

	var decoded TunnelConfig
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatalf("json.Unmarshal failed: %v", err)
	}
	if err := decoded.Validate(); err != nil {
		t.Fatalf("decoded.Validate() failed: %v", err)
	}
	if !decoded.BlockAds || !decoded.BlockTrackers || !decoded.EffectiveMultiHop() || !decoded.EffectiveTrafficPadding() {
		t.Fatalf("round-trip lost fields: %+v", decoded)
	}

	bad := Default()
	bad.MTU = 900
	if err := bad.Validate(); err == nil {
		t.Fatal("expected validation error for MTU below 1200")
	}

	badProto := Default()
	badProto.Protocol = Protocol("unknown")
	if err := badProto.Validate(); err == nil {
		t.Fatal("expected validation error for unknown protocol")
	}
}

func TestParseMasterMode(t *testing.T) {
	tests := map[string]MasterMode{
		"off":        ModeOff,
		"dns":        ModeDNS,
		"dns-only":   ModeDNS,
		"speed":      ModeSpeed,
		"full-speed": ModeSpeed,
		"mask":       ModeMask,
		"full-mask":  ModeMask,
	}
	for input, want := range tests {
		got, err := ParseMasterMode(input)
		if err != nil {
			t.Fatalf("ParseMasterMode(%q) error: %v", input, err)
		}
		if got != want {
			t.Fatalf("ParseMasterMode(%q) = %q, want %q", input, got, want)
		}
	}
	if _, err := ParseMasterMode("invalid"); err == nil {
		t.Fatal("expected error for invalid mode")
	}
}

func TestGenerateAnonymousID(t *testing.T) {
	id1, err := GenerateAnonymousID()
	if err != nil {
		t.Fatalf("GenerateAnonymousID failed: %v", err)
	}
	id2, err := GenerateAnonymousID()
	if err != nil {
		t.Fatalf("GenerateAnonymousID failed: %v", err)
	}
	parts := strings.Split(id1, " ")
	if len(parts) != 4 {
		t.Fatalf("expected 4 groups in %q", id1)
	}
	for _, g := range parts {
		if len(g) != 4 {
			t.Fatalf("expected 4-digit group in %q, got %q", id1, g)
		}
	}
	if id1 == id2 {
		t.Fatalf("expected distinct cryptographically random IDs, got identical %q", id1)
	}
}

func TestNewDNSProvidersNextDNSAndMullvad(t *testing.T) {
	if !DNSNextDNSDoH.Valid() || DNSNextDNSDoH.Endpoint() != "https://dns.nextdns.io" {
		t.Fatalf("unexpected NextDNS provider config: %q", DNSNextDNSDoH.Endpoint())
	}
	if !DNSMullvadDoH.Valid() || DNSMullvadDoH.Endpoint() != "https://dns.mullvad.net/dns-query" {
		t.Fatalf("unexpected Mullvad DNS provider config: %q", DNSMullvadDoH.Endpoint())
	}
}
