package onevpncore

import (
	"crypto/rand"
	"encoding/binary"
	"io"
	"math/big"
	"sync"
	"sync/atomic"
	"time"

	"github.com/Diniboy1123/usque/api"
)

const (
	paddingMinPayload = 64
	paddingMaxPayload = 960
	paddingDstPort    = 9 // UDP Discard (RFC 863)
)

var paddingDstIPv4 = [4]byte{1, 1, 1, 1}

type pooledPacket struct {
	data    []byte
	poolPtr *[]byte
}

// paddedTunnelDevice wraps an api.TunnelDevice and injects jittered,
// randomized-size UDP Discard decoy packets from srcIPv4 to 1.1.1.1:9 so packet
// sizes and timing patterns are obscured while Full Mask Traffic Padding is on.
type paddedTunnelDevice struct {
	inner     api.TunnelDevice
	srcIPv4   [4]byte
	bufPool   sync.Pool
	realCh    chan pooledPacket
	decoyCh   chan []byte
	errCh     chan error
	stopCh    chan struct{}
	lastReal  atomic.Int64
	closeOnce sync.Once
	wg        sync.WaitGroup
}

func newPaddedTunnelDevice(inner api.TunnelDevice, srcIPv4 [4]byte) *paddedTunnelDevice {
	d := &paddedTunnelDevice{
		inner:   inner,
		srcIPv4: srcIPv4,
		bufPool: sync.Pool{
			New: func() any {
				b := make([]byte, 2048)
				return &b
			},
		},
		realCh:  make(chan pooledPacket, 32),
		decoyCh: make(chan []byte, 8),
		errCh:   make(chan error, 1),
		stopCh:  make(chan struct{}),
	}
	d.lastReal.Store(time.Now().UnixNano())
	d.wg.Add(2)
	go d.readLoop()
	go d.decoyLoop()
	return d
}

func (d *paddedTunnelDevice) readLoop() {
	defer d.wg.Done()
	for {
		ptr := d.bufPool.Get().(*[]byte)
		buf := *ptr
		n, err := d.inner.ReadPacket(buf)
		if err != nil {
			d.bufPool.Put(ptr)
			select {
			case d.errCh <- err:
			default:
			}
			return
		}
		if n <= 0 {
			d.bufPool.Put(ptr)
			continue
		}
		d.lastReal.Store(time.Now().UnixNano())
		pkt := pooledPacket{data: buf[:n], poolPtr: ptr}
		select {
		case d.realCh <- pkt:
		case <-d.stopCh:
			d.bufPool.Put(ptr)
			return
		}
	}
}

func (d *paddedTunnelDevice) decoyLoop() {
	defer d.wg.Done()
	for {
		delay := nextPaddingInterval(time.Since(time.Unix(0, d.lastReal.Load())) < 3*time.Second)
		timer := time.NewTimer(delay)
		select {
		case <-d.stopCh:
			timer.Stop()
			return
		case <-timer.C:
		}
		pkt := buildDecoyIPv4Packet(d.srcIPv4)
		if len(pkt) == 0 {
			continue
		}
		select {
		case d.decoyCh <- pkt:
		default:
			// Drop decoy if consumer is already saturated with real traffic.
		}
	}
}

func (d *paddedTunnelDevice) ReadPacket(buf []byte) (int, error) {
	// Always prioritize real traffic over decoy packets.
	select {
	case pkt := <-d.realCh:
		n := copy(buf, pkt.data)
		if pkt.poolPtr != nil {
			d.bufPool.Put(pkt.poolPtr)
		}
		return n, nil
	default:
	}

	select {
	case pkt := <-d.realCh:
		n := copy(buf, pkt.data)
		if pkt.poolPtr != nil {
			d.bufPool.Put(pkt.poolPtr)
		}
		return n, nil
	case decoy := <-d.decoyCh:
		return copy(buf, decoy), nil
	case err := <-d.errCh:
		return 0, err
	case <-d.stopCh:
		return 0, io.EOF
	}
}

func (d *paddedTunnelDevice) WritePacket(pkt []byte) error {
	return d.inner.WritePacket(pkt)
}

func (d *paddedTunnelDevice) Close() error {
	d.closeOnce.Do(func() {
		close(d.stopCh)
	})
	// Wait briefly for decoyLoop; readLoop may be blocked on inner.ReadPacket until inner closes.
	return nil
}

func nextPaddingInterval(active bool) time.Duration {
	if active {
		return cryptoRandDuration(250, 850)
	}
	return cryptoRandDuration(1800, 3500)
}

func cryptoRandDuration(minMs, maxMs int64) time.Duration {
	if maxMs <= minMs {
		return time.Duration(minMs) * time.Millisecond
	}
	n, err := rand.Int(rand.Reader, big.NewInt(maxMs-minMs+1))
	if err != nil {
		return time.Duration(minMs) * time.Millisecond
	}
	return time.Duration(minMs+n.Int64()) * time.Millisecond
}

func buildDecoyIPv4Packet(srcIPv4 [4]byte) []byte {
	span := big.NewInt(paddingMaxPayload - paddingMinPayload + 1)
	n, err := rand.Int(rand.Reader, span)
	payloadLen := paddingMinPayload
	if err == nil {
		payloadLen += int(n.Int64())
	}

	var portBuf [2]byte
	_, _ = rand.Read(portBuf[:])
	srcPort := uint16(49152) + (binary.BigEndian.Uint16(portBuf[:]) % 16383)

	udpLen := 8 + payloadLen
	totalLen := 20 + udpLen
	pkt := make([]byte, totalLen)
	pkt[0] = 0x45
	binary.BigEndian.PutUint16(pkt[2:4], uint16(totalLen))
	pkt[8] = 64
	pkt[9] = 17
	copy(pkt[12:16], srcIPv4[:])
	copy(pkt[16:20], paddingDstIPv4[:])
	binary.BigEndian.PutUint16(pkt[10:12], ipv4HeaderChecksum(pkt[:20]))

	udp := pkt[20:totalLen]
	binary.BigEndian.PutUint16(udp[0:2], srcPort)
	binary.BigEndian.PutUint16(udp[2:4], paddingDstPort)
	binary.BigEndian.PutUint16(udp[4:6], uint16(udpLen))
	_, _ = rand.Read(udp[8:])
	binary.BigEndian.PutUint16(udp[6:8], udpChecksumIPv4(pkt[12:16], pkt[16:20], udp))
	return pkt
}
