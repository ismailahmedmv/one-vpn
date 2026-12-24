package parser

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

func TestParseVLESSRealityAndCDN(t *testing.T) {
	uri := "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=www.microsoft.com&pbk=abc123&sid=01ab&type=tcp#Tokyo-Reality"
	p, err := Parse(uri)
	if err != nil {
		t.Fatalf("Parse VLESS Reality failed: %v", err)
	}
	if p.Protocol != config.ProtocolVLESSReality {
		t.Fatalf("Protocol = %q, want %q", p.Protocol, config.ProtocolVLESSReality)
	}
	if p.Host != "relay.example" || p.Port != 443 {
		t.Fatalf("unexpected endpoint %s:%d", p.Host, p.Port)
	}
	if !p.IsFullMaskCapable {
		t.Fatal("expected Reality profile to be Full Mask capable")
	}
	if p.Name != "Tokyo Reality" {
		t.Fatalf("Name = %q, want %q", p.Name, "Tokyo Reality")
	}
	if p.Outbound == nil || p.Outbound.PublicKey != "abc123" || p.Outbound.SNI != "www.microsoft.com" {
		t.Fatalf("unexpected outbound: %+v", p.Outbound)
	}
	marshaled, err := json.Marshal(p)
	if err != nil {
		t.Fatalf("json.Marshal failed: %v", err)
	}
	if strings.Contains(string(marshaled), "11111111-2222-3333-4444-555555555555") {
		t.Fatal("serialized ImportedProfile leaked VLESS UUID")
	}

	cdnURI := "vless://11111111-2222-3333-4444-555555555555@cdn.example?security=tls&type=xhttp&path=%2Fedge#Edge_CDN"
	cdn, err := Parse(cdnURI)
	if err != nil {
		t.Fatalf("Parse VLESS XHTTP CDN failed: %v", err)
	}
	if cdn.Protocol != config.ProtocolVLESSXHTTPCDN || cdn.Port != 443 || !cdn.IsFullMaskCapable {
		t.Fatalf("unexpected CDN parse: %+v", cdn)
	}
	if cdn.Name != "Edge CDN" {
		t.Fatalf("Name = %q, want %q", cdn.Name, "Edge CDN")
	}
}

func TestParseVLESSRejectsMissingRealityFields(t *testing.T) {
	bad := "vless://11111111-2222-3333-4444-555555555555@relay.example:443?security=reality&sni=example.com"
	_, err := Parse(bad)
	if !errors.Is(err, ErrMissingField) {
		t.Fatalf("expected ErrMissingField, got %v", err)
	}

	noUUID := "vless://relay.example:443?security=tls"
	if _, err := Parse(noUUID); !errors.Is(err, ErrMissingField) {
		t.Fatalf("expected ErrMissingField for missing UUID, got %v", err)
	}
}

func TestParseHysteria2(t *testing.T) {
	for _, uri := range []string{
		"hy2://secret@hy.example:8443?sni=hy.example&obfs=salamander#Edge-Hy2",
		"hysteria2://secret@hy2.example?sni=hy2.example",
	} {
		p, err := Parse(uri)
		if err != nil {
			t.Fatalf("Parse(%q) failed: %v", uri, err)
		}
		if p.Protocol != config.ProtocolHysteria2 || !p.IsFullMaskCapable {
			t.Fatalf("unexpected Hysteria 2 profile: %+v", p)
		}
	}
}

func TestParseWireGuardINI(t *testing.T) {
	wg := `
[Interface]
PrivateKey = super-secret-private-key
Address = 10.66.0.2/32

[Peer]
PublicKey = peer-public-key
Endpoint = 198.51.100.10:51820
AllowedIPs = 0.0.0.0/0
`
	p, err := Parse(wg)
	if err != nil {
		t.Fatalf("Parse WireGuard failed: %v", err)
	}
	if p.Protocol != config.ProtocolWireGuard || p.Host != "198.51.100.10" || p.Port != 51820 {
		t.Fatalf("unexpected WireGuard profile: %+v", p)
	}
	if p.IsFullMaskCapable {
		t.Fatal("WireGuard should not be Full Mask capable")
	}

	// Ensure private key is never leaked in JSON serialization.
	b, err := json.Marshal(p)
	if err != nil {
		t.Fatalf("json.Marshal failed: %v", err)
	}
	if strings.Contains(string(b), "super-secret-private-key") {
		t.Fatal("serialized ImportedProfile leaked raw WireGuard PrivateKey")
	}

	// IPv6 endpoint support.
	wg6 := "[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nEndpoint = [2001:db8::1]:51820\n"
	p6, err := Parse(wg6)
	if err != nil {
		t.Fatalf("Parse IPv6 WireGuard failed: %v", err)
	}
	if p6.Host != "2001:db8::1" || p6.Port != 51820 {
		t.Fatalf("unexpected IPv6 WireGuard endpoint: %s:%d", p6.Host, p6.Port)
	}
}

func TestParseOpenVPNAndSecurityHardening(t *testing.T) {
	ovpn := `
client
dev tun
proto udp
remote de100.example-vpn.net 1194
`
	p, err := Parse(ovpn)
	if err != nil {
		t.Fatalf("Parse OpenVPN failed: %v", err)
	}
	if p.Protocol != config.ProtocolOpenVPN || p.Host != "de100.example-vpn.net" || p.Port != 1194 {
		t.Fatalf("unexpected OpenVPN profile: %+v", p)
	}
	if p.IsFullMaskCapable {
		t.Fatal("OpenVPN should not be Full Mask capable")
	}

	// Reject dangerous external script / plugin directives.
	for _, unsafeLine := range []string{
		"script-security 2",
		"up /etc/openvpn/update-resolv-conf",
		"down /bin/sh",
		"plugin /tmp/evil.so",
		"tls-verify /tmp/verify.sh",
		"route-pre-down /tmp/cleanup.sh",
		"management 127.0.0.1 7505",
	} {
		unsafeOVPN := "client\nremote vpn.example.net 1194\n" + unsafeLine + "\n"
		if _, err := Parse(unsafeOVPN); !errors.Is(err, ErrUnsafeDirective) {
			t.Fatalf("expected ErrUnsafeDirective for %q, got %v", unsafeLine, err)
		}
	}

	// Reject shell metacharacters and loopback/link-local/0.0.0.0/8 SSRF hosts (including secondary remote lines).
	for _, bad := range []string{
		"client\nremote evil.com;id 1194\n",
		"client\nremote 127.0.0.1 1194\n",
		"client\nremote 169.254.169.254 1194\n",
		"client\nremote localhost 1194\n",
		"client\nremote 0.0.0.0 1194\n",
		"client\nremote 0.1.2.3 1194\n",
		"client\nremote vpn.example.net 1194\nremote 127.0.0.1 1194\n",
	} {
		if _, err := Parse(bad); !errors.Is(err, ErrInvalidHost) {
			t.Fatalf("expected ErrInvalidHost for %q, got %v", bad, err)
		}
	}

	// Reject WireGuard wg-quick shell-hook keys.
	for _, hook := range []string{"PreUp", "PostUp", "PreDown", "PostDown"} {
		badWG := "[Interface]\nPrivateKey = k\n" + hook + " = /bin/sh -c id\n[Peer]\nPublicKey = p\nEndpoint = 198.51.100.10:51820\n"
		if _, err := Parse(badWG); !errors.Is(err, ErrUnsafeDirective) {
			t.Fatalf("expected ErrUnsafeDirective for WireGuard %s, got %v", hook, err)
		}
	}

	// Reject non-numeric or empty ports in WireGuard and OpenVPN.
	if _, err := Parse("client\nremote vpn.example.net notaport\n"); !errors.Is(err, ErrMissingField) {
		t.Fatalf("expected ErrMissingField for bad OpenVPN port, got %v", err)
	}
	if _, err := Parse("[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nEndpoint = 198.51.100.10:bad\n"); !errors.Is(err, ErrMissingField) {
		t.Fatalf("expected ErrMissingField for bad WireGuard port, got %v", err)
	}
	if _, err := Parse("vless://11111111-2222-3333-4444-555555555555@127.0.0.1:443?security=tls"); !errors.Is(err, ErrInvalidHost) {
		t.Fatalf("expected ErrInvalidHost for loopback VLESS target, got %v", err)
	}
}

func TestParseErrorCases(t *testing.T) {
	if _, err := Parse("   "); !errors.Is(err, ErrEmpty) {
		t.Fatalf("expected ErrEmpty, got %v", err)
	}
	if _, err := Parse("not-a-valid-config"); !errors.Is(err, ErrUnsupportedFormat) {
		t.Fatalf("expected ErrUnsupportedFormat, got %v", err)
	}
	oversized := strings.Repeat("a", MaxConfigBytes+1)
	if _, err := Parse(oversized); !errors.Is(err, ErrConfigTooLarge) {
		t.Fatalf("expected ErrConfigTooLarge, got %v", err)
	}
}
