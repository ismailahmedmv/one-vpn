package onevpncore

import (
	"encoding/base64"
	"encoding/hex"
	"strings"
	"testing"
)

func testBase64Key(fill byte) string {
	b := make([]byte, 32)
	for i := range b {
		b[i] = fill + byte(i)
	}
	return base64.StdEncoding.EncodeToString(b)
}

func TestParseWireGuardConfigValid(t *testing.T) {
	priv := testBase64Key(1)
	pub := testBase64Key(40)
	psk := testBase64Key(80)

	raw := `
# Sample config
[Interface]
PrivateKey = ` + priv + `
Address = 10.66.66.2/32, fd42:42:42::2/128
DNS = 1.1.1.2, 1.0.0.2
MTU = 1380

[Peer]
PublicKey = ` + pub + `
PresharedKey = ` + psk + `
Endpoint = 198.51.100.10:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
`
	parsed, err := parseWireGuardInternal(raw)
	if err != nil {
		t.Fatalf("parseWireGuardInternal: %v", err)
	}
	if parsed.info.IPv4 != "10.66.66.2" {
		t.Fatalf("got IPv4=%q", parsed.info.IPv4)
	}
	if parsed.info.IPv6 != "fd42:42:42::2" {
		t.Fatalf("got IPv6=%q", parsed.info.IPv6)
	}
	if parsed.info.DNS != "1.1.1.2" {
		t.Fatalf("got DNS=%q", parsed.info.DNS)
	}
	if parsed.info.EndpointHost != "198.51.100.10" {
		t.Fatalf("got EndpointHost=%q", parsed.info.EndpointHost)
	}
	if parsed.info.MTU != 1380 {
		t.Fatalf("got MTU=%d", parsed.info.MTU)
	}

	privRaw, _ := base64.StdEncoding.DecodeString(priv)
	pubRaw, _ := base64.StdEncoding.DecodeString(pub)
	if !strings.Contains(parsed.uapi, "private_key="+hex.EncodeToString(privRaw)) {
		t.Fatalf("UAPI missing private_key hex")
	}
	if !strings.Contains(parsed.uapi, "public_key="+hex.EncodeToString(pubRaw)) {
		t.Fatalf("UAPI missing public_key hex")
	}
	if !strings.Contains(parsed.uapi, "persistent_keepalive_interval=25") {
		t.Fatalf("UAPI missing keepalive")
	}
}

func TestParseWireGuardConfigRejectsInvalid(t *testing.T) {
	if _, err := ParseWireGuardConfig("[Interface]\nAddress = 10.8.0.2/32\n"); err == nil {
		t.Fatalf("expected error for missing PrivateKey")
	}
	if _, err := ParseWireGuardConfig("[Interface]\nPrivateKey = not-a-key\n[Peer]\nPublicKey = also-bad\n"); err == nil {
		t.Fatalf("expected error for invalid PrivateKey")
	}
	priv := testBase64Key(1)
	if _, err := ParseWireGuardConfig("[Interface]\nPrivateKey = " + priv + "\n"); err == nil {
		t.Fatalf("expected error for missing [Peer]")
	}
}
