package failover

import (
	"context"
	"errors"
	"fmt"
	"net"
	"strings"
	"sync"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

var (
	ErrNoAdapterForProtocol = errors.New("no registered tunnel adapter supports protocol")
	ErrLicenseDisallowed    = errors.New("GPL/LGPL/AGPL adapter licenses are prohibited by One VPN non-GPL policy")
	ErrAllAttemptsFailed    = errors.New("all protocols in failover ladder failed")
)

// AdapterInfo describes a pluggable non-GPL tunnel engine (e.g., usque MIT,
// Leaf Apache-2.0, IPtProxy MIT, Arti MIT/Apache-2.0, Xray-core MPL-2.0,
// Hysteria 2 MIT, wireguard-go MIT).
type AdapterInfo struct {
	Name      string            `json:"name"`
	License   string            `json:"license"`
	Protocols []config.Protocol `json:"protocols"`
	Available bool              `json:"available"`
}

// Session describes an active tunnel connection produced by a TunnelAdapter.
type Session struct {
	Protocol       config.Protocol `json:"protocol"`
	AdapterName    string          `json:"adapterName"`
	AdapterLicense string          `json:"adapterLicense"`
	Simulated      bool            `json:"simulated"`
	StartedAt      time.Time       `json:"startedAt"`
	TrafficPadding bool            `json:"trafficPadding"`
	MultiHop       bool            `json:"multiHop"`
}

// TunnelAdapter is the non-GPL engine plug-in boundary used by One VPN desktop
// and mobile hosts to drive usque, Leaf, IPtProxy, Arti, Xray-core, Hysteria 2,
// or wireguard-go without linking any GPL code.
type TunnelAdapter interface {
	Info() AdapterInfo
	Supports(proto config.Protocol) bool
	Start(ctx context.Context, cfg config.TunnelConfig, proto config.Protocol) (*Session, error)
	Stop(ctx context.Context) error
	DialContext(ctx context.Context, network, address string) (net.Conn, error)
}

// AttemptResult records the outcome of a single protocol step in a failover run.
type AttemptResult struct {
	Attempt     int             `json:"attempt"`
	Protocol    config.Protocol `json:"protocol"`
	AdapterName string          `json:"adapterName,omitempty"`
	Success     bool            `json:"success"`
	Error       string          `json:"error,omitempty"`
	DurationMs  int64           `json:"durationMs"`
}

// ApprovedEngines catalogs the approved non-GPL engines documented in core/README.md.
func ApprovedEngines() []AdapterInfo {
	return []AdapterInfo{
		{
			Name:      "usque",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolMASQUE},
			Available: false,
		},
		{
			Name:      "leaf",
			License:   "Apache-2.0",
			Protocols: []config.Protocol{config.ProtocolMASQUE, config.ProtocolWireGuard},
			Available: false,
		},
		{
			Name:      "iptproxy",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolTorWebTunnel, config.ProtocolTorSnowflake},
			Available: false,
		},
		{
			Name:      "arti",
			License:   "MIT/Apache-2.0",
			Protocols: []config.Protocol{config.ProtocolTorWebTunnel, config.ProtocolTorSnowflake},
			Available: false,
		},
		{
			Name:      "xray-core",
			License:   "MPL-2.0",
			Protocols: []config.Protocol{config.ProtocolVLESSReality, config.ProtocolVLESSXHTTPCDN},
			Available: false,
		},
		{
			Name:      "hysteria2",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolHysteria2},
			Available: false,
		},
		{
			Name:      "wireguard-go",
			License:   "MIT",
			Protocols: []config.Protocol{config.ProtocolWireGuard},
			Available: false,
		},
	}
}

// FailoverOrder returns the canonical protocol failover ladder matching iOS/Android.
func FailoverOrder(profile config.RoutingProfile) []config.Protocol {
	if profile == config.ProfileFullMask {
		return []config.Protocol{
			config.ProtocolMASQUE,
			config.ProtocolTorWebTunnel,
			config.ProtocolTorSnowflake,
			config.ProtocolVLESSReality,
			config.ProtocolVLESSXHTTPCDN,
			config.ProtocolHysteria2,
			config.ProtocolWireGuard,
		}
	}
	return []config.Protocol{
		config.ProtocolMASQUE,
		config.ProtocolWireGuard,
		config.ProtocolTorWebTunnel,
		config.ProtocolTorSnowflake,
		config.ProtocolVLESSReality,
		config.ProtocolHysteria2,
		config.ProtocolVLESSXHTTPCDN,
	}
}

// LadderForRoute computes the ordered protocols to try for a given profile,
// user protocol override, and route-supported protocol list.
func LadderForRoute(profile config.RoutingProfile, preferred config.Protocol, supported []config.Protocol) []config.Protocol {
	if preferred != "" && preferred != config.ProtocolAutoStealth && preferred.Valid() {
		return []config.Protocol{preferred}
	}
	base := FailoverOrder(profile)
	if len(supported) == 0 {
		return base
	}
	allowed := make(map[config.Protocol]struct{}, len(supported))
	for _, p := range supported {
		allowed[p] = struct{}{}
	}
	filtered := make([]config.Protocol, 0, len(supported))
	for _, p := range base {
		if _, ok := allowed[p]; ok {
			filtered = append(filtered, p)
		}
	}
	if len(filtered) == 0 {
		return base
	}
	return filtered
}

// ValidateNonGPLLicense enforces One VPN's strict non-GPL dependency policy.
func ValidateNonGPLLicense(license string) error {
	clean := strings.ToUpper(strings.TrimSpace(license))
	if clean == "" {
		return fmt.Errorf("%w: empty license", ErrLicenseDisallowed)
	}
	if strings.Contains(clean, "GPL") {
		return fmt.Errorf("%w: %s", ErrLicenseDisallowed, license)
	}
	return nil
}

// Registry holds registered non-GPL TunnelAdapters in priority order.
type Registry struct {
	mu       sync.RWMutex
	adapters []TunnelAdapter
}

// NewRegistry creates an empty adapter registry.
func NewRegistry() *Registry {
	return &Registry{}
}

// Register adds a non-GPL TunnelAdapter to the registry.
func (r *Registry) Register(adapter TunnelAdapter) error {
	if adapter == nil {
		return errors.New("adapter must not be nil")
	}
	info := adapter.Info()
	if err := ValidateNonGPLLicense(info.License); err != nil {
		return err
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.adapters = append(r.adapters, adapter)
	return nil
}

// Find returns the first registered adapter supporting proto, or nil.
func (r *Registry) Find(proto config.Protocol) TunnelAdapter {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, a := range r.adapters {
		if a.Supports(proto) {
			return a
		}
	}
	return nil
}

// List returns metadata for all registered adapters.
func (r *Registry) List() []AdapterInfo {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]AdapterInfo, 0, len(r.adapters))
	for _, a := range r.adapters {
		out = append(out, a.Info())
	}
	return out
}

// DirectFallbackAdapter is a zero-dependency MIT stdlib adapter used when no
// native external tunnel binary (usque/IPtProxy/Xray-core) is linked into the
// host process yet. Sessions are marked Simulated=true to keep status honest.
type DirectFallbackAdapter struct {
	dialer *net.Dialer
}

// NewDirectFallbackAdapter creates the default stdlib fallback adapter.
func NewDirectFallbackAdapter() *DirectFallbackAdapter {
	return &DirectFallbackAdapter{
		dialer: &net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
		},
	}
}

func (a *DirectFallbackAdapter) Info() AdapterInfo {
	return AdapterInfo{
		Name:    "direct-fallback",
		License: "MIT",
		Protocols: []config.Protocol{
			config.ProtocolAutoStealth,
			config.ProtocolMASQUE,
			config.ProtocolTorWebTunnel,
			config.ProtocolTorSnowflake,
			config.ProtocolVLESSReality,
			config.ProtocolVLESSXHTTPCDN,
			config.ProtocolHysteria2,
			config.ProtocolWireGuard,
			config.ProtocolOpenVPN,
		},
		Available: true,
	}
}

func (a *DirectFallbackAdapter) Supports(proto config.Protocol) bool {
	return proto.Valid()
}

func (a *DirectFallbackAdapter) Start(_ context.Context, cfg config.TunnelConfig, proto config.Protocol) (*Session, error) {
	return &Session{
		Protocol:       proto,
		AdapterName:    "direct-fallback",
		AdapterLicense: "MIT",
		Simulated:      true,
		StartedAt:      time.Now().UTC(),
		TrafficPadding: cfg.EffectiveTrafficPadding(),
		MultiHop:       cfg.EffectiveMultiHop(),
	}, nil
}

func (a *DirectFallbackAdapter) Stop(_ context.Context) error {
	return nil
}

func (a *DirectFallbackAdapter) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	return a.dialer.DialContext(ctx, network, address)
}

// Controller manages protocol failover and ensures only a single active
// transport adapter runs per session (respecting tight memory budgets).
type Controller struct {
	registry  *Registry
	mu        sync.RWMutex
	active    TunnelAdapter
	session   *Session
	lastGood  map[config.RoutingProfile]config.Protocol
	onAttempt func(AttemptResult)
}

// NewController creates a failover Controller backed by registry.
func NewController(registry *Registry) *Controller {
	return &Controller{
		registry: registry,
		lastGood: make(map[config.RoutingProfile]config.Protocol),
	}
}

// SetAttemptObserver installs an optional callback notified after each failover step.
func (c *Controller) SetAttemptObserver(fn func(AttemptResult)) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.onAttempt = fn
}

// Connect runs the failover ladder for cfg, stopping any previous active session first.
func (c *Controller) Connect(ctx context.Context, cfg config.TunnelConfig, supported []config.Protocol) (*Session, []AttemptResult, error) {
	if err := c.Disconnect(ctx); err != nil {
		return nil, nil, err
	}

	ladder := cfg.FailoverLadder
	if len(ladder) == 0 {
		ladder = LadderForRoute(cfg.RoutingProfile, cfg.Protocol, supported)
	} else {
		ladder = append([]config.Protocol(nil), ladder...)
	}

	if cfg.Tactics.ReplayLastKnownGood && cfg.Protocol == config.ProtocolAutoStealth {
		c.mu.RLock()
		prev, ok := c.lastGood[cfg.RoutingProfile]
		c.mu.RUnlock()
		if ok {
			ladder = promoteProtocol(ladder, prev)
		}
	}

	timeout := time.Duration(cfg.Tactics.HandshakeTimeoutMs) * time.Millisecond
	if timeout <= 0 {
		timeout = 4 * time.Second
	}

	var (
		attempts []AttemptResult
		lastErr  error
	)

	c.mu.RLock()
	observer := c.onAttempt
	c.mu.RUnlock()

	for i, proto := range ladder {
		if err := ctx.Err(); err != nil {
			return nil, attempts, err
		}

		start := time.Now()
		adapter := c.registry.Find(proto)
		if adapter == nil {
			res := AttemptResult{
				Attempt:    i + 1,
				Protocol:   proto,
				Success:    false,
				Error:      ErrNoAdapterForProtocol.Error(),
				DurationMs: time.Since(start).Milliseconds(),
			}
			attempts = append(attempts, res)
			if observer != nil {
				observer(res)
			}
			lastErr = fmt.Errorf("%w: %s", ErrNoAdapterForProtocol, proto)
			continue
		}

		attemptCtx, cancel := context.WithTimeout(ctx, timeout)
		sess, err := adapter.Start(attemptCtx, cfg, proto)
		cancel()

		res := AttemptResult{
			Attempt:     i + 1,
			Protocol:    proto,
			AdapterName: adapter.Info().Name,
			Success:     err == nil && sess != nil,
			DurationMs:  time.Since(start).Milliseconds(),
		}
		if err != nil {
			res.Error = err.Error()
			lastErr = err
			attempts = append(attempts, res)
			if observer != nil {
				observer(res)
			}
			continue
		}
		if sess == nil {
			res.Error = "adapter returned nil session"
			lastErr = errors.New(res.Error)
			attempts = append(attempts, res)
			if observer != nil {
				observer(res)
			}
			continue
		}

		// Ensure effective padding and multi-hop metadata match config invariants.
		sess.TrafficPadding = cfg.EffectiveTrafficPadding()
		sess.MultiHop = cfg.EffectiveMultiHop()

		attempts = append(attempts, res)
		if observer != nil {
			observer(res)
		}

		c.mu.Lock()
		c.active = adapter
		c.session = sess
		c.lastGood[cfg.RoutingProfile] = proto
		c.mu.Unlock()

		cp := *sess
		return &cp, attempts, nil
	}

	if lastErr != nil {
		return nil, attempts, fmt.Errorf("%w: %v", ErrAllAttemptsFailed, lastErr)
	}
	return nil, attempts, ErrAllAttemptsFailed
}

// Disconnect cleanly stops the active adapter if one is running.
func (c *Controller) Disconnect(ctx context.Context) error {
	c.mu.Lock()
	active := c.active
	c.active = nil
	c.session = nil
	c.mu.Unlock()

	if active != nil {
		return active.Stop(ctx)
	}
	return nil
}

// ActiveSession returns a copy of the current Session, or nil if disconnected.
func (c *Controller) ActiveSession() *Session {
	c.mu.RLock()
	defer c.mu.RUnlock()
	if c.session == nil {
		return nil
	}
	cp := *c.session
	return &cp
}

// ActiveAdapter returns the currently running TunnelAdapter, or nil if disconnected.
func (c *Controller) ActiveAdapter() TunnelAdapter {
	c.mu.RLock()
	defer c.mu.RUnlock()
	return c.active
}

func promoteProtocol(ladder []config.Protocol, target config.Protocol) []config.Protocol {
	idx := -1
	for i, p := range ladder {
		if p == target {
			idx = i
			break
		}
	}
	if idx <= 0 {
		return ladder
	}
	out := make([]config.Protocol, 0, len(ladder))
	out = append(out, target)
	out = append(out, ladder[:idx]...)
	out = append(out, ladder[idx+1:]...)
	return out
}
