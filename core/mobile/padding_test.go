package onevpncore

import (
	"encoding/binary"
	"io"
	"net/netip"
	"testing"
	"time"
)

func TestBuildDecoyIPv4PacketValidChecksums(t *testing.T) {
	src := netip.MustParseAddr("172.16.0.2").As4()
	pkt := buildDecoyIPv4Packet(src)
	if len(pkt) < 28+paddingMinPayload || len(pkt) > 28+paddingMaxPayload {
		t.Fatalf("unexpected decoy packet length: %d", len(pkt))
	}
	if pkt[0]>>4 != 4 || pkt[9] != 17 {
		t.Fatal("decoy packet must be IPv4 UDP")
	}
	if ipv4HeaderChecksum(pkt[:20]) != 0 {
		t.Fatal("invalid IPv4 header checksum on decoy packet")
	}
	if binary.BigEndian.Uint16(pkt[22:24]) != paddingDstPort {
		t.Fatalf("expected dst port %d, got %d", paddingDstPort, binary.BigEndian.Uint16(pkt[22:24]))
	}
	if udpChecksumIPv4(pkt[12:16], pkt[16:20], pkt[20:]) != 0xffff {
		t.Fatal("invalid UDP checksum on decoy packet")
	}
}

func TestPaddedTunnelDevicePassesRealAndClosesCleanly(t *testing.T) {
	want := []byte("real-packet-bytes")
	ch := make(chan []byte, 1)
	ch <- want
	inner := &blockingStubDev{ch: ch}
	dev := newPaddedTunnelDevice(inner, [4]byte{172, 16, 0, 2})
	defer dev.Close()

	buf := make([]byte, 2048)
	n, err := dev.ReadPacket(buf)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if string(buf[:n]) != string(want) {
		t.Fatalf("expected %q, got %q", want, buf[:n])
	}
	if err := dev.Close(); err != nil {
		t.Fatalf("close error: %v", err)
	}
	close(ch)
	time.Sleep(20 * time.Millisecond)
}

type blockingStubDev struct {
	ch chan []byte
}

func (b *blockingStubDev) ReadPacket(buf []byte) (int, error) {
	pkt, ok := <-b.ch
	if !ok {
		return 0, io.EOF
	}
	return copy(buf, pkt), nil
}

func (b *blockingStubDev) WritePacket(pkt []byte) error {
	return nil
}
