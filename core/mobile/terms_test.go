package onevpncore

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestNoRegistrationBeforeTermsAreAccepted(t *testing.T) {
	path := filepath.Join(t.TempDir(), "usque-config.json")
	if _, err := EnsureRegistered(path, "test", false); !errors.Is(err, errTermsNotAccepted) {
		t.Fatalf("expected errTermsNotAccepted, got %v", err)
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("no registration may be saved: %v", err)
	}
}

// Always-on VPN must keep working after an update that adds the terms question.
func TestRegisteredDeviceConnectsWithoutAnAnswer(t *testing.T) {
	path := filepath.Join(t.TempDir(), "usque-config.json")
	saved := `{"private_key":"made-up","endpoint_pub_key":"made-up","ipv4":"172.16.0.2","endpoint_v4":"192.0.2.1"}`
	if err := os.WriteFile(path, []byte(saved), 0o600); err != nil {
		t.Fatal(err)
	}
	info, err := EnsureRegistered(path, "test", false)
	if err != nil {
		t.Fatal(err)
	}
	if info.IPv4 != "172.16.0.2" {
		t.Fatalf("unexpected address %q", info.IPv4)
	}
}
