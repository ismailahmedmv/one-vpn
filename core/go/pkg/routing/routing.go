package routing

import (
	"embed"
	"fmt"
	"net"
	"net/netip"
	"os"
	"strings"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

//go:embed lists/regional-direct-domains.txt lists/ad-domains.txt lists/tracker-domains.txt lists/free-bootstrap-catalog.json
var embeddedLists embed.FS

// Rules evaluates regional direct bypass, optional ad/tracker blocking, and
// private IPv4/IPv6 detection with exact parity to the iOS and Android clients.
// All domain-list lookups run in O(labels) constant time with zero allocations.
type Rules struct {
	regionalDirect map[string]struct{}
	adDomains      map[string]struct{}
	trackerDomains map[string]struct{}
}

// BypassOptions configures a ShouldBypass evaluation.
type BypassOptions struct {
	Profile               config.RoutingProfile
	RegionalDirectEnabled bool
	LANBypass             bool
	CustomRules           []string
	SelectedAppIDs        []string
	SplitMode             config.SplitTunnelMode
}

// LoadEmbedded constructs Rules from the bundled routing and filter lists.
func LoadEmbedded() (*Rules, error) {
	reg, err := readEmbeddedDomainList("lists/regional-direct-domains.txt")
	if err != nil {
		return nil, err
	}
	ads, err := readEmbeddedDomainList("lists/ad-domains.txt")
	if err != nil {
		return nil, err
	}
	trackers, err := readEmbeddedDomainList("lists/tracker-domains.txt")
	if err != nil {
		return nil, err
	}
	return &Rules{
		regionalDirect: reg,
		adDomains:      ads,
		trackerDomains: trackers,
	}, nil
}

// LoadFromFiles constructs Rules from text files on disk. Any empty path loads an empty set.
func LoadFromFiles(regionalPath, adPath, trackerPath string) (*Rules, error) {
	reg, err := readFileDomainList(regionalPath)
	if err != nil {
		return nil, err
	}
	ads, err := readFileDomainList(adPath)
	if err != nil {
		return nil, err
	}
	trackers, err := readFileDomainList(trackerPath)
	if err != nil {
		return nil, err
	}
	return &Rules{
		regionalDirect: reg,
		adDomains:      ads,
		trackerDomains: trackers,
	}, nil
}

// NewRules builds Rules directly from in-memory domain slices.
func NewRules(regional, ads, trackers []string) *Rules {
	return &Rules{
		regionalDirect: sliceToSet(regional),
		adDomains:      sliceToSet(ads),
		trackerDomains: sliceToSet(trackers),
	}
}

// RegionalDirectCount returns the number of loaded regional direct suffixes.
func (r *Rules) RegionalDirectCount() int {
	if r == nil {
		return 0
	}
	return len(r.regionalDirect)
}

// AdDomainCount returns the number of loaded ad filter domain suffixes.
func (r *Rules) AdDomainCount() int {
	if r == nil {
		return 0
	}
	return len(r.adDomains)
}

// TrackerDomainCount returns the number of loaded tracker filter domain suffixes.
func (r *Rules) TrackerDomainCount() int {
	if r == nil {
		return 0
	}
	return len(r.trackerDomains)
}

// Normalize lowercases, trims whitespace, strips a trailing dot, and removes
// a leading "www." prefix to match iOS RoutingRules.normalize.
func Normalize(host string) string {
	clean := strings.ToLower(strings.TrimSpace(host))
	clean = strings.TrimSuffix(clean, ".")
	clean = strings.TrimPrefix(clean, "www.")
	return clean
}

// StripHostPort extracts the host from "host:port" or "[ipv6]:port", or returns host as-is.
func StripHostPort(hostport string) string {
	trimmed := strings.TrimSpace(hostport)
	if h, _, err := net.SplitHostPort(trimmed); err == nil {
		return strings.Trim(h, "[]")
	}
	return strings.Trim(trimmed, "[]")
}

// MatchSuffix reports whether normalizedHost equals suffix or is a subdomain of suffix.
func MatchSuffix(normalizedHost, suffix string) bool {
	if normalizedHost == "" || suffix == "" {
		return false
	}
	if normalizedHost == suffix {
		return true
	}
	if len(normalizedHost) <= len(suffix) {
		return false
	}
	offset := len(normalizedHost) - len(suffix)
	return normalizedHost[offset-1] == '.' && normalizedHost[offset:] == suffix
}

// matchInSet walks dot-separated suffixes of normalizedHost in O(labels) time
// with zero heap allocations.
func matchInSet(normalizedHost string, set map[string]struct{}) bool {
	if normalizedHost == "" || len(set) == 0 {
		return false
	}
	candidate := normalizedHost
	for {
		if _, ok := set[candidate]; ok {
			return true
		}
		dot := strings.IndexByte(candidate, '.')
		if dot < 0 || dot == len(candidate)-1 {
			return false
		}
		candidate = candidate[dot+1:]
	}
}

// ShouldBlockDomain evaluates optional DNS/proxy-level ad and tracker filters
// adapted from One Browser. Both toggles default to false.
func (r *Rules) ShouldBlockDomain(host string, blockAds, blockTrackers bool) bool {
	if r == nil || (!blockAds && !blockTrackers) {
		return false
	}
	normalized := Normalize(StripHostPort(host))
	if normalized == "" {
		return false
	}
	if blockAds && matchInSet(normalized, r.adDomains) {
		return true
	}
	if blockTrackers && matchInSet(normalized, r.trackerDomains) {
		return true
	}
	return false
}

// ShouldBypass determines whether traffic for host should bypass the VPN tunnel
// and connect directly, matching iOS RoutingRules.shouldBypass semantics.
func (r *Rules) ShouldBypass(host string, opts BypassOptions) bool {
	normalized := Normalize(StripHostPort(host))
	if normalized == "" {
		return false
	}

	if opts.LANBypass && (IsPrivateIP(normalized) || normalized == "localhost" || strings.HasSuffix(normalized, ".local")) {
		return true
	}

	matchedCustom := matchesCustomRules(normalized, opts.CustomRules)
	matchedApp := matchesSelectedApps(normalized, opts.SelectedAppIDs)
	matchedRegional := r != nil &&
		opts.Profile == config.ProfileFullMask &&
		opts.RegionalDirectEnabled &&
		matchInSet(normalized, r.regionalDirect)

	if opts.SplitMode == config.SplitModeInclude {
		return !(matchedCustom || matchedApp)
	}
	return matchedCustom || matchedApp || matchedRegional
}

func matchesCustomRules(normalizedHost string, customRules []string) bool {
	if len(customRules) == 0 {
		return false
	}
	var (
		parsedIP   netip.Addr
		ipChecked  bool
		hostIsAddr bool
	)
	for _, raw := range customRules {
		rule := strings.TrimSpace(raw)
		if rule == "" {
			continue
		}
		if strings.Contains(rule, "/") {
			prefix, err := netip.ParsePrefix(rule)
			if err != nil {
				continue
			}
			if !ipChecked {
				parsedIP, err = netip.ParseAddr(normalizedHost)
				hostIsAddr = err == nil
				ipChecked = true
			}
			if hostIsAddr && prefix.Contains(parsedIP) {
				return true
			}
			continue
		}
		if MatchSuffix(normalizedHost, Normalize(rule)) {
			return true
		}
	}
	return false
}

// IsPrivateIPv4 detects RFC1918, CGNAT (100.64.0.0/10), loopback (127.0.0.0/8),
// and link-local (169.254.0.0/16) IPv4 addresses with exact parity to iOS/Android.
func IsPrivateIPv4(address string) bool {
	addr, err := netip.ParseAddr(strings.TrimSpace(address))
	if err != nil || !addr.Is4() {
		return false
	}
	octets := addr.As4()
	a, b := octets[0], octets[1]
	if a == 10 || a == 127 {
		return true
	}
	if a == 192 && b == 168 {
		return true
	}
	if a == 172 && b >= 16 && b <= 31 {
		return true
	}
	if a == 100 && b >= 64 && b <= 127 {
		return true
	}
	if a == 169 && b == 254 {
		return true
	}
	return false
}

// IsPrivateIP detects private, loopback, CGNAT, or link-local IPv4 and IPv6 addresses.
func IsPrivateIP(address string) bool {
	trimmed := strings.Trim(strings.TrimSpace(address), "[]")
	addr, err := netip.ParseAddr(trimmed)
	if err != nil {
		return false
	}
	if addr.Is4() {
		return IsPrivateIPv4(addr.String())
	}
	if addr.Is4In6() {
		return IsPrivateIPv4(addr.Unmap().String())
	}
	return addr.IsLoopback() || addr.IsPrivate() || addr.IsLinkLocalUnicast() || addr.IsLinkLocalMulticast()
}

func readEmbeddedDomainList(name string) (map[string]struct{}, error) {
	data, err := embeddedLists.ReadFile(name)
	if err != nil {
		return nil, fmt.Errorf("read embedded list %q: %w", name, err)
	}
	return parseDomainList(string(data)), nil
}

func readFileDomainList(path string) (map[string]struct{}, error) {
	if strings.TrimSpace(path) == "" {
		return make(map[string]struct{}), nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read domain list %q: %w", path, err)
	}
	return parseDomainList(string(data)), nil
}

func parseDomainList(text string) map[string]struct{} {
	normalized := strings.ReplaceAll(text, "\r\n", "\n")
	lines := strings.Split(normalized, "\n")
	out := make(map[string]struct{}, len(lines))
	for _, line := range lines {
		entry := strings.TrimSpace(line)
		if entry == "" || strings.HasPrefix(entry, "#") {
			continue
		}
		if norm := Normalize(entry); norm != "" {
			out[norm] = struct{}{}
		}
	}
	return out
}

func sliceToSet(entries []string) map[string]struct{} {
	out := make(map[string]struct{}, len(entries))
	for _, entry := range entries {
		if norm := Normalize(entry); norm != "" {
			out[norm] = struct{}{}
		}
	}
	return out
}
