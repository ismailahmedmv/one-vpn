package config

import (
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"
	"strings"
)

// TunnelMode controls whether all traffic or only DNS queries use the tunnel.
type TunnelMode string

const (
	TunnelModeFull    TunnelMode = "full-tunnel"
	TunnelModeDNSOnly TunnelMode = "dns-only"
)

// RoutingProfile selects between maximum throughput and obfuscated stealth routing.
type RoutingProfile string

const (
	ProfileFullSpeed RoutingProfile = "full-speed"
	ProfileFullMask  RoutingProfile = "full-mask"
)

// SplitTunnelMode determines whether matched rules bypass or exclusively enter the tunnel.
type SplitTunnelMode string

const (
	SplitModeExclude SplitTunnelMode = "exclude"
	SplitModeInclude SplitTunnelMode = "include"
)

// MasterMode represents the 4-detent Master Switch positions: Off, DNS, Speed, Mask.
type MasterMode string

const (
	ModeOff   MasterMode = "off"
	ModeDNS   MasterMode = "dns"
	ModeSpeed MasterMode = "speed"
	ModeMask  MasterMode = "mask"
)

// ParseMasterMode parses short or full mode names into a canonical MasterMode.
func ParseMasterMode(raw string) (MasterMode, error) {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "off", "disconnected":
		return ModeOff, nil
	case "dns", "dns-only":
		return ModeDNS, nil
	case "speed", "full-speed":
		return ModeSpeed, nil
	case "mask", "full-mask":
		return ModeMask, nil
	default:
		return "", fmt.Errorf("unsupported mode %q (expected off, dns, speed, or mask)", raw)
	}
}

// Protocol identifies a supported One VPN tunnel transport.
type Protocol string

const (
	ProtocolAutoStealth   Protocol = "auto-stealth"
	ProtocolMASQUE        Protocol = "masque"
	ProtocolTorWebTunnel  Protocol = "tor-webtunnel"
	ProtocolTorSnowflake  Protocol = "tor-snowflake"
	ProtocolVLESSReality  Protocol = "vless-reality"
	ProtocolVLESSXHTTPCDN Protocol = "vless-xhttp-cdn"
	ProtocolHysteria2     Protocol = "hysteria2"
	ProtocolWireGuard     Protocol = "wireguard"
	ProtocolOpenVPN       Protocol = "openvpn"
)

// Valid reports whether p is a recognized protocol value.
func (p Protocol) Valid() bool {
	switch p {
	case ProtocolAutoStealth,
		ProtocolMASQUE,
		ProtocolTorWebTunnel,
		ProtocolTorSnowflake,
		ProtocolVLESSReality,
		ProtocolVLESSXHTTPCDN,
		ProtocolHysteria2,
		ProtocolWireGuard,
		ProtocolOpenVPN:
		return true
	default:
		return false
	}
}

// DisplayName returns the human-readable name matching the iOS and Android clients.
func (p Protocol) DisplayName() string {
	switch p {
	case ProtocolAutoStealth:
		return "Automatic"
	case ProtocolMASQUE:
		return "Cloudflare MASQUE"
	case ProtocolTorWebTunnel:
		return "Tor WebTunnel"
	case ProtocolTorSnowflake:
		return "Tor Snowflake"
	case ProtocolVLESSReality:
		return "VLESS Reality"
	case ProtocolVLESSXHTTPCDN:
		return "VLESS XHTTP CDN"
	case ProtocolHysteria2:
		return "Hysteria 2"
	case ProtocolWireGuard:
		return "WireGuard"
	case ProtocolOpenVPN:
		return "OpenVPN"
	default:
		return string(p)
	}
}

// IsFullMaskCapable reports whether the protocol supports obfuscated Full Mask routing.
func (p Protocol) IsFullMaskCapable() bool {
	switch p {
	case ProtocolAutoStealth,
		ProtocolTorWebTunnel,
		ProtocolTorSnowflake,
		ProtocolVLESSReality,
		ProtocolVLESSXHTTPCDN,
		ProtocolHysteria2:
		return true
	default:
		return false
	}
}

// DNSProvider identifies a supported encrypted or system DNS resolver.
type DNSProvider string

const (
	DNSCloudflareDoH     DNSProvider = "cloudflare-doh"
	DNSCloudflareMalware DNSProvider = "cloudflare-malware"
	DNSCloudflareFamily  DNSProvider = "cloudflare-family"
	DNSNextDNSDoH        DNSProvider = "nextdns-doh"
	DNSMullvadDoH        DNSProvider = "mullvad-doh"
	DNSQuad9DoH          DNSProvider = "quad9-doh"
	DNSAdGuardDoH        DNSProvider = "adguard-doh"
	DNSSystem            DNSProvider = "system"
)

// Valid reports whether d is a recognized DNS provider.
func (d DNSProvider) Valid() bool {
	switch d {
	case DNSCloudflareDoH,
		DNSCloudflareMalware,
		DNSCloudflareFamily,
		DNSNextDNSDoH,
		DNSMullvadDoH,
		DNSQuad9DoH,
		DNSAdGuardDoH,
		DNSSystem:
		return true
	default:
		return false
	}
}

// Endpoint returns the DoH endpoint URL (or "system") for the DNS provider.
func (d DNSProvider) Endpoint() string {
	switch d {
	case DNSCloudflareDoH:
		return "https://cloudflare-dns.com/dns-query"
	case DNSCloudflareMalware:
		return "https://security.cloudflare-dns.com/dns-query"
	case DNSCloudflareFamily:
		return "https://family.cloudflare-dns.com/dns-query"
	case DNSNextDNSDoH:
		return "https://dns.nextdns.io"
	case DNSMullvadDoH:
		return "https://dns.mullvad.net/dns-query"
	case DNSQuad9DoH:
		return "https://dns.quad9.net/dns-query"
	case DNSAdGuardDoH:
		return "https://dns.adguard-dns.com/dns-query"
	case DNSSystem:
		return "system"
	default:
		return ""
	}
}

// MultiHopConfig configures optional two-relay routing (effective only in Full Mask).
type MultiHopConfig struct {
	Enabled       bool   `json:"enabled"`
	EntryServerID string `json:"entryServerId,omitempty"`
	ExitServerID  string `json:"exitServerId,omitempty"`
}

// DNSConfig specifies the active DNS provider and endpoint.
type DNSConfig struct {
	Provider DNSProvider `json:"provider"`
	Endpoint string      `json:"endpoint"`
}

// RoutingConfig configures split-tunneling, regional direct bypass, and LAN bypass.
type RoutingConfig struct {
	SplitMode            SplitTunnelMode `json:"splitMode,omitempty"`
	BypassRegionalDirect bool            `json:"bypassRegionalDirect"`
	BypassLAN            bool            `json:"bypassLan"`
	BypassPrivateCIDRs   []string        `json:"bypassPrivateCidrs"`
	BypassDomainsFile    string          `json:"bypassDomainsFile,omitempty"`
	AdDomainsFile        string          `json:"adDomainsFile,omitempty"`
	TrackerDomainsFile   string          `json:"trackerDomainsFile,omitempty"`
	SelectedAppIDs       []string        `json:"selectedAppIds,omitempty"`
	CustomRules          []string        `json:"customRules,omitempty"`
}

// OutboundConfig carries protocol-specific outbound parameters for custom transports.
type OutboundConfig struct {
	Host         string `json:"host,omitempty"`
	Port         int    `json:"port,omitempty"`
	UUID         string `json:"uuid,omitempty"`
	SNI          string `json:"sni,omitempty"`
	PublicKey    string `json:"publicKey,omitempty"`
	ShortID      string `json:"shortId,omitempty"`
	Fingerprint  string `json:"fingerprint,omitempty"`
	Transport    string `json:"transport,omitempty"`
	Path         string `json:"path,omitempty"`
	Obfs         string `json:"obfs,omitempty"`
	ObfsPassword string `json:"obfsPassword,omitempty"`
	Endpoint     string `json:"endpoint,omitempty"`
}

// TacticsConfig tunes adaptive failover and network-resilience behavior.
type TacticsConfig struct {
	HandshakeTimeoutMs         int  `json:"handshakeTimeoutMs"`
	StaggerDelayMs             int  `json:"staggerDelayMs"`
	TLSFragment                bool `json:"tlsFragment"`
	ReplayLastKnownGood        bool `json:"replayLastKnownGood"`
	AutoHotSwapOnNetworkChange bool `json:"autoHotSwapOnNetworkChange"`
}

// TunnelConfig mirrors core/schemas/tunnel-config.schema.json.
type TunnelConfig struct {
	Version        int             `json:"version"`
	ServerID       string          `json:"serverId"`
	ExitCountry    string          `json:"exitCountry,omitempty"`
	TunnelMode     TunnelMode      `json:"tunnelMode"`
	Protocol       Protocol        `json:"protocol"`
	FailoverLadder []Protocol      `json:"failoverLadder,omitempty"`
	RoutingProfile RoutingProfile  `json:"routingProfile"`
	KillSwitch     bool            `json:"killSwitch"`
	PostQuantum    bool            `json:"postQuantum"`
	TrafficPadding bool            `json:"trafficPadding"`
	BlockAds       bool            `json:"blockAds"`
	BlockTrackers  bool            `json:"blockTrackers"`
	MultiHop       MultiHopConfig  `json:"multiHop"`
	MTU            int             `json:"mtu,omitempty"`
	DNS            DNSConfig       `json:"dns"`
	Routing        RoutingConfig   `json:"routing"`
	Outbound       *OutboundConfig `json:"outbound,omitempty"`
	Tactics        TacticsConfig   `json:"tactics"`

	// EngineDir is a private folder where an engine keeps its registration.
	EngineDir string `json:"-"`
	// CloudflareTermsAccepted is true when the user accepted Cloudflare's current terms.
	CloudflareTermsAccepted bool `json:"-"`
}

// DefaultPrivateCIDRs returns RFC1918, loopback, CGNAT, and link-local ranges.
func DefaultPrivateCIDRs() []string {
	return []string{
		"10.0.0.0/8",
		"127.0.0.0/8",
		"172.16.0.0/12",
		"192.168.0.0/16",
		"100.64.0.0/10",
		"169.254.0.0/16",
	}
}

// Default returns a zero-server-cost TunnelConfig matching the iOS/Android defaults.
func Default() TunnelConfig {
	return TunnelConfig{
		Version:        1,
		ServerID:       "auto-stealth-cn",
		TunnelMode:     TunnelModeFull,
		Protocol:       ProtocolAutoStealth,
		RoutingProfile: ProfileFullSpeed,
		KillSwitch:     true,
		PostQuantum:    true,
		TrafficPadding: false,
		BlockAds:       false,
		BlockTrackers:  false,
		MultiHop: MultiHopConfig{
			Enabled: false,
		},
		MTU: 1280,
		DNS: DNSConfig{
			Provider: DNSCloudflareMalware,
			Endpoint: DNSCloudflareMalware.Endpoint(),
		},
		Routing: RoutingConfig{
			SplitMode:            SplitModeExclude,
			BypassRegionalDirect: false,
			BypassLAN:            true,
			BypassPrivateCIDRs:   DefaultPrivateCIDRs(),
			BypassDomainsFile:    "regional-direct-domains.txt",
			AdDomainsFile:        "ad-domains.txt",
			TrackerDomainsFile:   "tracker-domains.txt",
			SelectedAppIDs:       []string{"wechat", "alipay", "taobao"},
			CustomRules:          []string{"home-nas.local", "192.168.10.0/24"},
		},
		Tactics: TacticsConfig{
			HandshakeTimeoutMs:         4000,
			StaggerDelayMs:             350,
			TLSFragment:                true,
			ReplayLastKnownGood:        true,
			AutoHotSwapOnNetworkChange: true,
		},
	}
}

// IsFullMaskActive reports whether Full Mask is currently active in full-tunnel mode.
func (c TunnelConfig) IsFullMaskActive() bool {
	return c.TunnelMode == TunnelModeFull && c.RoutingProfile == ProfileFullMask
}

// EffectiveTrafficPadding returns true when explicitly enabled or automatically
// enforced in Full Mask + full-tunnel mode.
func (c TunnelConfig) EffectiveTrafficPadding() bool {
	return c.TrafficPadding || c.IsFullMaskActive()
}

// EffectiveMultiHop returns true only when Multi-Hop is enabled AND Full Mask
// is active in full-tunnel mode.
func (c TunnelConfig) EffectiveMultiHop() bool {
	return c.MultiHop.Enabled && c.IsFullMaskActive()
}

// Clone returns a deep copy of TunnelConfig so concurrent callers never share slices.
func (c TunnelConfig) Clone() TunnelConfig {
	out := c
	if c.FailoverLadder != nil {
		out.FailoverLadder = append([]Protocol(nil), c.FailoverLadder...)
	}
	if c.Routing.BypassPrivateCIDRs != nil {
		out.Routing.BypassPrivateCIDRs = append([]string(nil), c.Routing.BypassPrivateCIDRs...)
	}
	if c.Routing.SelectedAppIDs != nil {
		out.Routing.SelectedAppIDs = append([]string(nil), c.Routing.SelectedAppIDs...)
	}
	if c.Routing.CustomRules != nil {
		out.Routing.CustomRules = append([]string(nil), c.Routing.CustomRules...)
	}
	if c.Outbound != nil {
		cp := *c.Outbound
		out.Outbound = &cp
	}
	return out
}

// Validate checks that the configuration conforms to tunnel-config.schema.json.
func (c TunnelConfig) Validate() error {
	if c.Version != 1 {
		return fmt.Errorf("unsupported config version %d (expected 1)", c.Version)
	}
	if strings.TrimSpace(c.ServerID) == "" {
		return errors.New("serverId must not be empty")
	}
	if c.TunnelMode != TunnelModeFull && c.TunnelMode != TunnelModeDNSOnly {
		return fmt.Errorf("invalid tunnelMode %q", c.TunnelMode)
	}
	if !c.Protocol.Valid() {
		return fmt.Errorf("invalid protocol %q", c.Protocol)
	}
	for _, p := range c.FailoverLadder {
		if !p.Valid() || p == ProtocolAutoStealth {
			return fmt.Errorf("invalid failoverLadder protocol %q", p)
		}
	}
	if c.RoutingProfile != ProfileFullSpeed && c.RoutingProfile != ProfileFullMask {
		return fmt.Errorf("invalid routingProfile %q", c.RoutingProfile)
	}
	if c.MTU != 0 && (c.MTU < 1200 || c.MTU > 1500) {
		return fmt.Errorf("mtu %d out of range (1200..1500)", c.MTU)
	}
	if !c.DNS.Provider.Valid() {
		return fmt.Errorf("invalid dns.provider %q", c.DNS.Provider)
	}
	if strings.TrimSpace(c.DNS.Endpoint) == "" {
		return errors.New("dns.endpoint must not be empty")
	}
	if c.Routing.SplitMode != "" && c.Routing.SplitMode != SplitModeExclude && c.Routing.SplitMode != SplitModeInclude {
		return fmt.Errorf("invalid routing.splitMode %q", c.Routing.SplitMode)
	}
	if c.Outbound != nil && c.Outbound.Port != 0 && (c.Outbound.Port < 1 || c.Outbound.Port > 65535) {
		return fmt.Errorf("outbound.port %d out of range (1..65535)", c.Outbound.Port)
	}
	return nil
}

// GenerateAnonymousID creates a cryptographically random 16-digit anonymous ID
// formatted as four 4-digit groups ("XXXX XXXX XXXX XXXX").
func GenerateAnonymousID() (string, error) {
	groups := make([]string, 4)
	upper := big.NewInt(9000)
	for i := range groups {
		n, err := rand.Int(rand.Reader, upper)
		if err != nil {
			return "", fmt.Errorf("generate anonymous id: %w", err)
		}
		groups[i] = fmt.Sprintf("%04d", 1000+n.Int64())
	}
	return strings.Join(groups, " "), nil
}
