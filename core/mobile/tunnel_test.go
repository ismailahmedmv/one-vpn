package onevpncore

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"errors"
	"testing"
)

func TestStripEndpointPort(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"162.159.198.1:0", "162.159.198.1"},
		{"162.159.198.1:443", "162.159.198.1"},
		{"[2606:4700:103::]:0", "2606:4700:103::"},
		{"162.159.198.1", "162.159.198.1"},
		{"2606:4700:103::", "2606:4700:103::"},
		{"  ", ""},
	}
	for _, tc := range cases {
		if got := stripEndpointPort(tc.in); got != tc.want {
			t.Errorf("stripEndpointPort(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestGenerateSelfSignedCert(t *testing.T) {
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("GenerateKey: %v", err)
	}
	chain, err := generateSelfSignedCert(priv)
	if err != nil {
		t.Fatalf("generateSelfSignedCert: %v", err)
	}
	if len(chain) != 1 || len(chain[0]) == 0 {
		t.Fatalf("expected 1 non-empty DER cert, got %d", len(chain))
	}
	parsed, err := x509.ParseCertificate(chain[0])
	if err != nil {
		t.Fatalf("ParseCertificate: %v", err)
	}
	if !parsed.PublicKey.(*ecdsa.PublicKey).Equal(&priv.PublicKey) {
		t.Fatalf("cert public key mismatch")
	}
}

type fakeBridge struct {
	readPkt  []byte
	readErr  error
	written  [][]byte
	writeErr error
}

func (f *fakeBridge) ReadPacket() ([]byte, error) {
	if f.readErr != nil {
		return nil, f.readErr
	}
	return f.readPkt, nil
}

func (f *fakeBridge) WritePacket(pkt []byte) error {
	if f.writeErr != nil {
		return f.writeErr
	}
	f.written = append(f.written, pkt)
	return nil
}

func TestBridgeTunnelDevice(t *testing.T) {
	src := []byte{0x45, 0x00, 0x00, 0x20, 0xDE, 0xAD}
	fb := &fakeBridge{readPkt: src}
	dev := &bridgeTunnelDevice{bridge: fb}

	buf := make([]byte, 4)
	n, err := dev.ReadPacket(buf)
	if err != nil {
		t.Fatalf("ReadPacket: %v", err)
	}
	if n != 4 || !bytes.Equal(buf, src[:4]) {
		t.Fatalf("ReadPacket got n=%d buf=%x", n, buf)
	}

	if err := dev.WritePacket(src); err != nil {
		t.Fatalf("WritePacket: %v", err)
	}
	if len(fb.written) != 1 || !bytes.Equal(fb.written[0], src) {
		t.Fatalf("WritePacket mismatch: %+v", fb.written)
	}

	fb.readErr = errors.New("eof")
	if _, err := dev.ReadPacket(buf); err == nil {
		t.Fatalf("expected ReadPacket error")
	}
}
