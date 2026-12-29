package daemon

import (
	"context"
	"embed"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/parser"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/routing"
)

//go:embed ui/index.html
var embeddedUI embed.FS

const (
	Version            = "1.2.1"
	DefaultProxyAddr   = "127.0.0.1:10808"
	DefaultControlAddr = "127.0.0.1:10809"
	maxCustomProfiles  = 64

	// CloudflareTermsVersion is the date on Cloudflare's terms. Change it when they
	// change, here and in ui/index.html, and the console asks again.
	CloudflareTermsVersion = "2024-10-18"
	CloudflareTermsURL     = "https://www.cloudflare.com/application/terms/"
)

// errNoTunnel is returned instead of sending traffic outside a real tunnel.
var errNoTunnel = errors.New("no real tunnel adapter available; refusing to send traffic directly")

// Options configures the local One VPN desktop companion daemon.
type Options struct {
	ControlAddr string
	ProxyAddr   string
	InitialMode config.MasterMode
	ServeUI     bool
	UIDir       string
	Rules       *routing.Rules
	Catalog     *routing.BootstrapCatalog
	Registry    *failover.Registry
	// StateDir is where settings and imported profiles are kept between runs.
	// Empty keeps them in memory only.
	StateDir string
	// RequireTunnel refuses non-bypass proxy traffic from the start, for a caller
	// that is about to select Full Speed or Full Mask.
	RequireTunnel bool
	// AcceptCloudflareTerms records that the user accepted Cloudflare's terms on
	// the command line.
	AcceptCloudflareTerms bool
}

// StatsSnapshot reports aggregate local proxy decision counts (zero traffic logs).
type StatsSnapshot struct {
	ProxiedRequests       int64 `json:"proxiedRequests"`
	BypassedRequests      int64 `json:"bypassedRequests"`
	BlockedAdsAndTrackers int64 `json:"blockedAdsAndTrackers"`
}

// ListCounts reports the number of loaded filter and routing entries.
type ListCounts struct {
	RegionalDirectCount int `json:"regionalDirectCount"`
	AdDomainCount       int `json:"adDomainCount"`
	TrackerDomainCount  int `json:"trackerDomainCount"`
}

// StatusResponse is the JSON payload returned by GET /api/status and state mutations.
type StatusResponse struct {
	Version                 string                   `json:"version"`
	Mode                    config.MasterMode        `json:"mode"`
	Connected               bool                     `json:"connected"`
	State                   string                   `json:"state"`
	TunnelMode              config.TunnelMode        `json:"tunnelMode"`
	RoutingProfile          config.RoutingProfile    `json:"routingProfile"`
	ActiveProtocol          config.Protocol          `json:"activeProtocol"`
	ActiveRoute             string                   `json:"activeRoute"`
	ActiveRouteID           string                   `json:"activeRouteId"`
	ActiveRouteName         string                   `json:"activeRouteName"`
	ActiveRouteSubtitle     string                   `json:"activeRouteSubtitle"`
	AdapterName             string                   `json:"adapterName,omitempty"`
	AdapterLicense          string                   `json:"adapterLicense,omitempty"`
	Simulated               bool                     `json:"simulated"`
	ConnectedSince          *time.Time               `json:"connectedSince,omitempty"`
	ProxyAddr               string                   `json:"proxyAddr"`
	ControlAddr             string                   `json:"controlAddr"`
	EffectiveTrafficPadding bool                     `json:"effectiveTrafficPadding"`
	EffectiveMultiHop       bool                     `json:"effectiveMultiHop"`
	AnonymousID             string                   `json:"anonymousId"`
	Settings                config.TunnelConfig      `json:"settings"`
	Servers                 []routing.ServerNode     `json:"servers"`
	CustomProfiles          []parser.ImportedProfile `json:"customProfiles"`
	AppPacks                []routing.AppRulePack    `json:"appPacks"`
	Lists                   ListCounts               `json:"lists"`
	Stats                   StatsSnapshot            `json:"stats"`
	StorageWarning          string                   `json:"storageWarning,omitempty"`
}

// Daemon hosts the loopback control HTTP API (127.0.0.1:10809) and loopback
// HTTP CONNECT / SOCKS5 proxy listener (127.0.0.1:10808).
type Daemon struct {
	opts         Options
	rules        *routing.Rules
	catalog      *routing.BootstrapCatalog
	controller   *failover.Controller
	directDialer *net.Dialer

	modeMu sync.Mutex // serializes connect/disconnect transitions
	saveMu sync.Mutex // serializes writes of the state file; taken before mu

	mu                sync.RWMutex
	mode              config.MasterMode
	cfg               config.TunnelConfig
	anonymousID       string
	customProfiles    []parser.ImportedProfile
	dnsConnectedSince *time.Time
	// tunnelWanted stays set after a failed start, so traffic is refused until the
	// user picks Off or DNS Only, whatever the kill switch says.
	tunnelWanted      bool
	savedSettings     SettingsPatch // every setting the user changed
	acceptedTerms     string        // version of Cloudflare's terms
	savingDisabled    bool
	saveFailed        bool
	storageWarning    string
	directEpoch       uint64 // bumped when direct traffic stops being allowed
	controlAddrActual string
	proxyAddrActual   string

	httpSrv   *http.Server
	controlLn net.Listener
	proxyLn   net.Listener

	connsMu     sync.Mutex
	activeConns map[net.Conn]struct{}
	directConns map[net.Conn]struct{} // direct upstreams not covered by a bypass rule

	stopCh   chan struct{}
	stopOnce sync.Once
	wg       sync.WaitGroup

	proxiedCount  atomic.Int64
	bypassedCount atomic.Int64
	blockedCount  atomic.Int64
}

// ValidateLoopbackAddr ensures listen addresses strictly bind to loopback only
// (never 0.0.0.0, ::, or a LAN interface).
func ValidateLoopbackAddr(addr string) error {
	host, port, err := net.SplitHostPort(strings.TrimSpace(addr))
	if err != nil {
		return fmt.Errorf("invalid listen address %q: %w", addr, err)
	}
	if port == "" {
		return fmt.Errorf("listen address %q must include a port", addr)
	}
	cleanHost := strings.ToLower(strings.Trim(host, "[]"))
	if cleanHost == "localhost" {
		return nil
	}
	ip, err := netip.ParseAddr(cleanHost)
	if err != nil || !ip.IsLoopback() {
		return fmt.Errorf("refusing non-loopback bind address %q (use 127.0.0.1 or ::1)", addr)
	}
	return nil
}

// New constructs a Daemon with validated loopback bindings and embedded routing lists.
func New(opts Options) (*Daemon, error) {
	if opts.ControlAddr == "" {
		opts.ControlAddr = DefaultControlAddr
	}
	if opts.ProxyAddr == "" {
		opts.ProxyAddr = DefaultProxyAddr
	}
	if err := ValidateLoopbackAddr(opts.ControlAddr); err != nil {
		return nil, fmt.Errorf("control address: %w", err)
	}
	if err := ValidateLoopbackAddr(opts.ProxyAddr); err != nil {
		return nil, fmt.Errorf("proxy address: %w", err)
	}
	if opts.InitialMode == "" {
		opts.InitialMode = config.ModeOff
	}
	parsedMode, err := config.ParseMasterMode(string(opts.InitialMode))
	if err != nil {
		return nil, err
	}
	opts.InitialMode = parsedMode

	rules := opts.Rules
	if rules == nil {
		rules, err = routing.LoadEmbedded()
		if err != nil {
			return nil, fmt.Errorf("load embedded routing lists: %w", err)
		}
	}

	catalog := opts.Catalog
	if catalog == nil {
		catalog, err = routing.LoadEmbeddedCatalog()
		if err != nil {
			return nil, fmt.Errorf("load embedded bootstrap catalog: %w", err)
		}
	}

	reg := opts.Registry
	if reg == nil {
		reg = failover.NewRegistry()
	}

	anonID, err := config.GenerateAnonymousID()
	if err != nil {
		return nil, err
	}

	d := &Daemon{
		opts:         opts,
		rules:        rules,
		catalog:      catalog,
		controller:   failover.NewController(reg),
		directDialer: &net.Dialer{Timeout: 10 * time.Second, KeepAlive: 30 * time.Second},
		mode:         config.ModeOff,
		cfg:          config.Default(),
		anonymousID:  anonID,
		activeConns:  make(map[net.Conn]struct{}),
		directConns:  make(map[net.Conn]struct{}),
		stopCh:       make(chan struct{}),
		tunnelWanted: opts.RequireTunnel,
	}
	d.loadState()
	if opts.AcceptCloudflareTerms {
		d.acceptedTerms = CloudflareTermsVersion
	}

	if opts.InitialMode != config.ModeOff {
		if _, err := d.SetMode(context.Background(), opts.InitialMode); err != nil {
			return nil, err
		}
	}
	return d, nil
}

// Start binds the loopback control API and loopback proxy listeners and serves requests.
func (d *Daemon) Start(ctx context.Context) error {
	controlLn, err := net.Listen("tcp", d.opts.ControlAddr)
	if err != nil {
		return fmt.Errorf("listen control API on %s: %w", d.opts.ControlAddr, err)
	}
	proxyLn, err := net.Listen("tcp", d.opts.ProxyAddr)
	if err != nil {
		_ = controlLn.Close()
		return fmt.Errorf("listen local proxy on %s: %w", d.opts.ProxyAddr, err)
	}

	srv := &http.Server{
		Handler:           d.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	d.mu.Lock()
	d.controlLn = controlLn
	d.proxyLn = proxyLn
	d.httpSrv = srv
	d.controlAddrActual = controlLn.Addr().String()
	d.proxyAddrActual = proxyLn.Addr().String()
	d.mu.Unlock()

	// Keeps the anonymous ID of a first run. Only the process that owns the ports writes.
	d.saveState()

	d.wg.Add(2)
	go func() {
		defer d.wg.Done()
		_ = srv.Serve(controlLn)
	}()
	go func() {
		defer d.wg.Done()
		d.serveProxy(proxyLn)
	}()

	go func() {
		select {
		case <-ctx.Done():
			shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			_ = d.Shutdown(shutdownCtx)
		case <-d.stopCh:
		}
	}()

	return nil
}

// Shutdown gracefully stops listeners, active proxy connections, and the active tunnel session.
func (d *Daemon) Shutdown(ctx context.Context) error {
	var firstErr error
	d.stopOnce.Do(func() {
		close(d.stopCh)

		d.mu.RLock()
		srv := d.httpSrv
		proxyLn := d.proxyLn
		d.mu.RUnlock()

		if proxyLn != nil {
			if err := proxyLn.Close(); err != nil && !errors.Is(err, net.ErrClosed) {
				firstErr = err
			}
		}
		d.closeAllProxyConns()

		if srv != nil {
			if err := srv.Shutdown(ctx); err != nil && firstErr == nil {
				firstErr = err
			}
		}
		if err := d.controller.Disconnect(ctx); err != nil && firstErr == nil {
			firstErr = err
		}
		d.wg.Wait()
	})
	return firstErr
}

// ControlAddr returns the active loopback control API address.
func (d *Daemon) ControlAddr() string {
	d.mu.RLock()
	defer d.mu.RUnlock()
	if d.controlAddrActual != "" {
		return d.controlAddrActual
	}
	return d.opts.ControlAddr
}

// ProxyAddr returns the active loopback HTTP CONNECT / SOCKS5 proxy address.
func (d *Daemon) ProxyAddr() string {
	d.mu.RLock()
	defer d.mu.RUnlock()
	if d.proxyAddrActual != "" {
		return d.proxyAddrActual
	}
	return d.opts.ProxyAddr
}

// SetMode switches between off, dns, speed, and mask modes safely.
func (d *Daemon) SetMode(ctx context.Context, mode config.MasterMode) (StatusResponse, error) {
	parsed, err := config.ParseMasterMode(string(mode))
	if err != nil {
		return StatusResponse{}, err
	}

	d.modeMu.Lock()
	defer d.modeMu.Unlock()

	switch parsed {
	case config.ModeOff:
		if err := d.controller.Disconnect(ctx); err != nil {
			return StatusResponse{}, err
		}
		d.mu.Lock()
		d.mode = config.ModeOff
		d.tunnelWanted = false
		d.dnsConnectedSince = nil
		d.mu.Unlock()
		return d.Status(), nil

	case config.ModeDNS:
		if err := d.controller.Disconnect(ctx); err != nil {
			return StatusResponse{}, err
		}
		now := time.Now().UTC()
		d.mu.Lock()
		d.mode = config.ModeDNS
		d.tunnelWanted = false
		d.cfg.TunnelMode = config.TunnelModeDNSOnly
		d.dnsConnectedSince = &now
		d.mu.Unlock()
		return d.Status(), nil

	case config.ModeSpeed, config.ModeMask:
		profile := config.ProfileFullSpeed
		if parsed == config.ModeMask {
			profile = config.ProfileFullMask
		}

		d.mu.Lock()
		d.tunnelWanted = true
		d.directEpoch++
		d.cfg.TunnelMode = config.TunnelModeFull
		d.cfg.RoutingProfile = profile
		d.dnsConnectedSince = nil
		cfgClone := d.cfg.Clone()
		cfgClone.EngineDir = d.opts.StateDir
		cfgClone.CloudflareTermsAccepted = d.acceptedTerms == CloudflareTermsVersion
		supported := d.supportedProtocolsLocked(cfgClone.ServerID)
		d.mu.Unlock()
		// Before connecting, so they also close when the tunnel fails to start.
		d.closeDirectConns()

		if _, _, err := d.controller.Connect(ctx, cfgClone, supported); err != nil {
			return StatusResponse{}, err
		}
		if !tunnelUsable(d.controller.ActiveSession()) {
			_ = d.controller.Disconnect(ctx)
			return StatusResponse{}, errNoTunnel
		}
		d.mu.Lock()
		d.mode = parsed
		d.mu.Unlock()
		return d.Status(), nil
	}

	return StatusResponse{}, fmt.Errorf("unsupported mode %q", mode)
}

// AcceptCloudflareTerms records that the user accepted this version of Cloudflare's terms.
func (d *Daemon) AcceptCloudflareTerms(version string) error {
	if version != CloudflareTermsVersion {
		return errors.New("Cloudflare's terms have changed. Reload this page to read them.")
	}
	d.mu.Lock()
	d.acceptedTerms = version
	d.mu.Unlock()
	d.saveState()
	return nil
}

// ImportProfile parses and stores a custom .ovpn, WireGuard, vless://, or hy2:// profile.
// If a tunnel mode is active and reconnecting fails, the profile stays stored and
// selected, and the result is a nil profile, the current status, and the error.
// Non-bypass proxy traffic is then refused until a reconnect succeeds or the mode changes.
func (d *Daemon) ImportProfile(raw string) (*parser.ImportedProfile, StatusResponse, error) {
	prof, err := parser.Parse(raw)
	if err != nil {
		return nil, StatusResponse{}, err
	}

	d.mu.Lock()
	d.customProfiles = append([]parser.ImportedProfile{*prof}, d.customProfiles...)
	if len(d.customProfiles) > maxCustomProfiles {
		d.customProfiles = d.customProfiles[:maxCustomProfiles]
	}
	d.cfg.ServerID = prof.ID
	if prof.Outbound != nil {
		ob := *prof.Outbound
		d.cfg.Outbound = &ob
	} else {
		d.cfg.Outbound = nil
	}
	d.recordSettingsLocked(SettingsPatch{ServerID: &prof.ID})
	activeMode := d.mode
	d.mu.Unlock()
	d.saveState()

	if activeMode == config.ModeSpeed || activeMode == config.ModeMask {
		if _, err := d.SetMode(context.Background(), activeMode); err != nil {
			return nil, d.Status(), fmt.Errorf("profile saved, but reconnect failed: %w", err)
		}
	}

	cp := *prof
	return &cp, d.Status(), nil
}

// UpdateSettings validates, applies, and saves a partial settings patch.
func (d *Daemon) UpdateSettings(ctx context.Context, patch SettingsPatch) (StatusResponse, error) {
	reconnectMode, err := d.applySettings(patch)
	if err != nil {
		return StatusResponse{}, err
	}
	d.saveState()
	if reconnectMode != config.ModeOff {
		return d.SetMode(ctx, reconnectMode)
	}
	return d.Status(), nil
}

// applySettings applies patch atomically. It returns the tunnel mode to reconnect,
// or ModeOff when no reconnect is needed.
func (d *Daemon) applySettings(patch SettingsPatch) (config.MasterMode, error) {
	// Validate enum inputs before taking the write lock.
	if patch.PreferredProtocol != nil {
		p := config.Protocol(strings.TrimSpace(*patch.PreferredProtocol))
		if !p.Valid() {
			return config.ModeOff, fmt.Errorf("invalid preferredProtocol %q", *patch.PreferredProtocol)
		}
	}
	if patch.DNSProvider != nil {
		p := config.DNSProvider(strings.TrimSpace(*patch.DNSProvider))
		if !p.Valid() {
			return config.ModeOff, fmt.Errorf("invalid dnsProvider %q", *patch.DNSProvider)
		}
	}
	if patch.SplitMode != nil {
		m := config.SplitTunnelMode(strings.TrimSpace(*patch.SplitMode))
		if m != config.SplitModeExclude && m != config.SplitModeInclude {
			return config.ModeOff, fmt.Errorf("invalid splitMode %q", *patch.SplitMode)
		}
	}

	var newAnonID string
	if patch.RegenerateAnonymousID != nil && *patch.RegenerateAnonymousID {
		var err error
		newAnonID, err = config.GenerateAnonymousID()
		if err != nil {
			return config.ModeOff, err
		}
	}

	needReconnect := false

	d.mu.Lock()
	if patch.RemoveProfileID != nil && *patch.RemoveProfileID != "" {
		target := *patch.RemoveProfileID
		filtered := make([]parser.ImportedProfile, 0, len(d.customProfiles))
		for _, p := range d.customProfiles {
			if p.ID != target {
				filtered = append(filtered, p)
			}
		}
		d.customProfiles = filtered
		if d.cfg.ServerID == target {
			d.cfg.ServerID = "auto-stealth-cn"
			d.cfg.Outbound = nil
			d.savedSettings.ServerID = nil
			needReconnect = true
		}
	}
	if patch.ServerID != nil && strings.TrimSpace(*patch.ServerID) != "" {
		id := strings.TrimSpace(*patch.ServerID)
		d.cfg.ServerID = id
		if strings.HasPrefix(id, "tor-exit-") && len(id) == len("tor-exit-")+2 {
			d.cfg.ExitCountry = strings.ToUpper(id[len("tor-exit-"):])
		} else {
			d.cfg.ExitCountry = ""
		}
		d.cfg.Outbound = d.outboundForRouteLocked(id)
		needReconnect = true
	}
	if patch.PreferredProtocol != nil {
		d.cfg.Protocol = config.Protocol(strings.TrimSpace(*patch.PreferredProtocol))
		needReconnect = true
	}
	if patch.DNSProvider != nil {
		prov := config.DNSProvider(strings.TrimSpace(*patch.DNSProvider))
		d.cfg.DNS = config.DNSConfig{
			Provider: prov,
			Endpoint: prov.Endpoint(),
		}
	}
	if patch.KillSwitch != nil {
		d.cfg.KillSwitch = *patch.KillSwitch
		if d.cfg.KillSwitch {
			d.directEpoch++
		}
	}
	if patch.PostQuantum != nil {
		d.cfg.PostQuantum = *patch.PostQuantum
	}
	if patch.TrafficPadding != nil {
		d.cfg.TrafficPadding = *patch.TrafficPadding
	}
	if patch.BlockAds != nil {
		d.cfg.BlockAds = *patch.BlockAds
	}
	if patch.BlockTrackers != nil {
		d.cfg.BlockTrackers = *patch.BlockTrackers
	}
	if patch.MultiHop != nil {
		d.cfg.MultiHop.Enabled = *patch.MultiHop
	}
	if patch.TLSFragmentation != nil {
		d.cfg.Tactics.TLSFragment = *patch.TLSFragmentation
	}
	if patch.AutoHotSwap != nil {
		d.cfg.Tactics.AutoHotSwapOnNetworkChange = *patch.AutoHotSwap
	}
	if patch.SplitMode != nil {
		d.cfg.Routing.SplitMode = config.SplitTunnelMode(strings.TrimSpace(*patch.SplitMode))
	}
	if patch.RegionalDirectBypass != nil {
		d.cfg.Routing.BypassRegionalDirect = *patch.RegionalDirectBypass
	}
	if patch.LANBypass != nil {
		d.cfg.Routing.BypassLAN = *patch.LANBypass
	}
	if patch.SelectedAppIDs != nil {
		cleanApps := make([]string, 0, len(*patch.SelectedAppIDs))
		for _, id := range *patch.SelectedAppIDs {
			trimmed := strings.ToLower(strings.TrimSpace(id))
			if trimmed != "" && len(trimmed) <= 64 && len(cleanApps) < 256 {
				cleanApps = append(cleanApps, trimmed)
			}
		}
		d.cfg.Routing.SelectedAppIDs = cleanApps
	}
	if patch.CustomRules != nil {
		cleanRules := make([]string, 0, len(*patch.CustomRules))
		for _, rule := range *patch.CustomRules {
			trimmed := strings.TrimSpace(rule)
			if trimmed != "" && len(trimmed) <= 253 && len(cleanRules) < 256 {
				cleanRules = append(cleanRules, trimmed)
			}
		}
		d.cfg.Routing.CustomRules = cleanRules
	}
	if newAnonID != "" {
		d.anonymousID = newAnonID
	}
	d.recordSettingsLocked(patch)
	activeMode := d.mode
	d.mu.Unlock()

	if patch.KillSwitch != nil && *patch.KillSwitch {
		d.closeDirectConns()
	}
	if needReconnect && (activeMode == config.ModeSpeed || activeMode == config.ModeMask) {
		return activeMode, nil
	}
	return config.ModeOff, nil
}

// Status returns a race-free snapshot of the daemon state, configuration, and counters.
func (d *Daemon) Status() StatusResponse {
	sess := d.controller.ActiveSession()

	d.mu.RLock()
	mode := d.mode
	cfgCopy := d.cfg.Clone()
	anonID := d.anonymousID
	dnsSince := d.dnsConnectedSince
	proxyAddr := d.proxyAddrActual
	if proxyAddr == "" {
		proxyAddr = d.opts.ProxyAddr
	}
	controlAddr := d.controlAddrActual
	if controlAddr == "" {
		controlAddr = d.opts.ControlAddr
	}
	profiles := append([]parser.ImportedProfile(nil), d.customProfiles...)
	routeName, routeSub := d.routeSummaryLocked(cfgCopy)
	storageWarning := d.storageWarning
	d.mu.RUnlock()

	// Never expose outbound credentials in the JSON settings payload.
	cfgCopy.Outbound = nil

	var servers []routing.ServerNode
	if d.catalog != nil {
		servers = append([]routing.ServerNode(nil), d.catalog.Servers...)
	}

	resp := StatusResponse{
		Version:                 Version,
		Mode:                    mode,
		Connected:               mode == config.ModeDNS || (mode != config.ModeOff && tunnelUsable(sess)),
		State:                   "disconnected",
		TunnelMode:              cfgCopy.TunnelMode,
		RoutingProfile:          cfgCopy.RoutingProfile,
		ActiveProtocol:          cfgCopy.Protocol,
		ActiveRoute:             routeName,
		ActiveRouteID:           cfgCopy.ServerID,
		ActiveRouteName:         routeName,
		ActiveRouteSubtitle:     routeSub,
		ProxyAddr:               proxyAddr,
		ControlAddr:             controlAddr,
		EffectiveTrafficPadding: cfgCopy.EffectiveTrafficPadding(),
		EffectiveMultiHop:       cfgCopy.EffectiveMultiHop(),
		AnonymousID:             anonID,
		Settings:                cfgCopy,
		Servers:                 servers,
		CustomProfiles:          profiles,
		AppPacks:                routing.AllAppPacks(),
		Lists: ListCounts{
			RegionalDirectCount: d.rules.RegionalDirectCount(),
			AdDomainCount:       d.rules.AdDomainCount(),
			TrackerDomainCount:  d.rules.TrackerDomainCount(),
		},
		Stats: StatsSnapshot{
			ProxiedRequests:       d.proxiedCount.Load(),
			BypassedRequests:      d.bypassedCount.Load(),
			BlockedAdsAndTrackers: d.blockedCount.Load(),
		},
		StorageWarning: storageWarning,
	}

	switch mode {
	case config.ModeDNS:
		resp.State = "connected"
		resp.ActiveProtocol = config.ProtocolAutoStealth
		resp.AdapterName = "dns-filter"
		resp.AdapterLicense = "MIT"
		resp.Simulated = false
		if dnsSince != nil {
			t := *dnsSince
			resp.ConnectedSince = &t
		}
	case config.ModeSpeed, config.ModeMask:
		if tunnelUsable(sess) {
			resp.State = "connected"
			resp.ActiveProtocol = sess.Protocol
			resp.AdapterName = sess.AdapterName
			resp.AdapterLicense = sess.AdapterLicense
			resp.Simulated = sess.Simulated
			t := sess.StartedAt
			resp.ConnectedSince = &t
		}
	}

	return resp
}

// tunnelUsable reports whether sess may carry traffic. Simulated sessions do not
// hide the user's IP, so they never count.
func tunnelUsable(sess *failover.Session) bool {
	return sess != nil && !sess.Simulated
}

func (d *Daemon) supportedProtocolsLocked(serverID string) []config.Protocol {
	for _, p := range d.customProfiles {
		if p.ID == serverID {
			return []config.Protocol{p.Protocol}
		}
	}
	if d.catalog != nil {
		if node := d.catalog.RouteByID(serverID); node != nil {
			return routing.ProtocolsForNode(node)
		}
	}
	return nil
}

func (d *Daemon) outboundForRouteLocked(serverID string) *config.OutboundConfig {
	for _, p := range d.customProfiles {
		if p.ID == serverID && p.Outbound != nil {
			cp := *p.Outbound
			return &cp
		}
	}
	return nil
}

func (d *Daemon) routeSummaryLocked(cfg config.TunnelConfig) (string, string) {
	multiHop := cfg.EffectiveMultiHop()
	for _, p := range d.customProfiles {
		if p.ID == cfg.ServerID {
			name := p.Name
			if multiHop {
				name = "Multi-Hop · " + name
			}
			return name, p.Protocol.DisplayName() + " · Custom profile"
		}
	}
	if d.catalog != nil {
		node := d.catalog.RouteByID(cfg.ServerID)
		if node == nil && len(d.catalog.Servers) > 0 {
			cp := d.catalog.Servers[0]
			node = &cp
		}
		if node != nil {
			name := node.Name
			if multiHop {
				name = "Multi-Hop · " + name
			}
			return name, node.City
		}
	}
	if multiHop {
		return "Multi-Hop · Automatic", "Zero-Server · Full Speed / Full Mask"
	}
	return "Automatic", "Zero-Server · Full Speed / Full Mask"
}
