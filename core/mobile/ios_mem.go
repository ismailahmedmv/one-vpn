//go:build ios

package onevpncore

import "runtime/debug"

// Keep Go runtime heap well below Apple's 50 MiB NEPacketTunnelProvider Jetsam ceiling.
func init() {
	debug.SetMemoryLimit(24 << 20)
	debug.SetGCPercent(50)
}
