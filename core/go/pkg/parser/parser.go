package parser

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"strconv"
	"strings"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

// MaxConfigBytes caps imported profile payloads to protect memory and parser bounds.
const MaxConfigBytes = 64 * 1024

var (
	ErrEmpty             = errors.New("paste a configuration before importing")
	ErrConfigTooLarge    = errors.New("configuration exceeds maximum supported size")
	ErrUnsupportedFormat = errors.New("supported formats: .ovpn, WireGuard (.conf / INI), vless://, hysteria2://, or hy2://")
	ErrInvalidURL        = errors.New("the link could not be parsed")
	ErrInvalidHost       = errors.New("invalid host or address")
	ErrUnsafeDirective   = errors.New("unsafe script or plugin directive rejected")
	ErrMissingField      = errors.New("missing required field")
)

// ImportedProfile represents a validated user-imported VPN configuration.
// RawConfig is intentionally excluded from JSON serialization so private keys
// and credentials are never returned over the local control API.
type ImportedProfile struct {
	ID                string                 `json:"id"`
	Name              string                 `json:"name"`
	Host              string                 `json:"host"`
	Port              int                    `json:"port"`
	Protocol          config.Protocol        `json:"protocol"`
	IsFullMaskCapable bool                   `json:"isFullMaskCapable"`
	Outbound          *config.OutboundConfig `json:"-"`
	Warnings          []string               `json:"warnings,omitempty"`
	RawConfig         string                 `json:"-"`
}

// Parse validates and parses vless://, hysteria2://, hy2://, WireGuard INI (.conf),
// and OpenVPN (.ovpn) user configurations without invoking any external command.
func Parse(rawInput string) (*ImportedProfile, error) {
	if len(rawInput) > MaxConfigBytes {
		return nil, ErrConfigTooLarge
	}
	if strings.ContainsRune(rawInput, 0) {
		return nil, ErrUnsupportedFormat
	}

	trimmed := strings.TrimSpace(rawInput)
	if trimmed == "" {
		return nil, ErrEmpty
	}

	lower := strings.ToLower(trimmed)
	if strings.HasPrefix(lower, "vless://") {
		return parseVLESS(trimmed)
	}
	if strings.HasPrefix(lower, "hysteria2://") || strings.HasPrefix(lower, "hy2://") {
		return parseHysteria2(trimmed)
	}
	if strings.Contains(lower, "[interface]") && strings.Contains(lower, "[peer]") {
		return parseWireGuard(trimmed)
	}
	if looksLikeOpenVPN(trimmed) {
		return parseOpenVPN(trimmed)
	}
	return nil, ErrUnsupportedFormat
}

func parseVLESS(raw string) (*ImportedProfile, error) {
	if strings.ContainsAny(raw, "\r\n") {
		return nil, ErrInvalidURL
	}
	u, err := url.Parse(raw)
	if err != nil {
		return nil, ErrInvalidURL
	}
	host := u.Hostname()
	if !isValidRemoteHost(host) {
		return nil, ErrInvalidHost
	}
	if u.User == nil || strings.TrimSpace(u.User.Username()) == "" {
		return nil, fmt.Errorf("%w: UUID", ErrMissingField)
	}
	uuid := strings.TrimSpace(u.User.Username())

	port, err := parsePortOrDefault(u.Port(), 443)
	if err != nil {
		return nil, fmt.Errorf("%w: valid port", ErrMissingField)
	}

	items := lowerQueryMap(u.Query())
	security := strings.ToLower(items["security"])
	transport := strings.ToLower(items["type"])
	if transport == "" {
		transport = "tcp"
	}
	isReality := security == "reality"
	if isReality && (items["pbk"] == "" || items["sni"] == "") {
		return nil, fmt.Errorf("%w: pbk and sni for Reality", ErrMissingField)
	}

	isCDN := transport == "xhttp" || transport == "ws"
	proto := config.ProtocolVLESSReality
	if isCDN {
		proto = config.ProtocolVLESSXHTTPCDN
	}
	stealthCapable := isReality || isCDN

	name := cleanFragment(u.Fragment)
	if name == "" {
		name = "VLESS · " + host
	}
	fp := items["fp"]
	if fp == "" {
		fp = "chrome"
	}

	return &ImportedProfile{
		ID:                newProfileID(),
		Name:              name,
		Host:              host,
		Port:              port,
		Protocol:          proto,
		IsFullMaskCapable: stealthCapable,
		Outbound: &config.OutboundConfig{
			Host:        host,
			Port:        port,
			UUID:        uuid,
			SNI:         items["sni"],
			PublicKey:   items["pbk"],
			ShortID:     items["sid"],
			Fingerprint: fp,
			Transport:   transport,
			Path:        items["path"],
		},
		RawConfig: raw,
	}, nil
}

func parseHysteria2(raw string) (*ImportedProfile, error) {
	if strings.ContainsAny(raw, "\r\n") {
		return nil, ErrInvalidURL
	}
	u, err := url.Parse(raw)
	if err != nil {
		return nil, ErrInvalidURL
	}
	host := u.Hostname()
	if !isValidRemoteHost(host) {
		return nil, ErrInvalidHost
	}
	port, err := parsePortOrDefault(u.Port(), 443)
	if err != nil {
		return nil, fmt.Errorf("%w: valid port", ErrMissingField)
	}

	items := lowerQueryMap(u.Query())
	name := cleanFragment(u.Fragment)
	if name == "" {
		name = "Hysteria 2 · " + host
	}

	return &ImportedProfile{
		ID:                newProfileID(),
		Name:              name,
		Host:              host,
		Port:              port,
		Protocol:          config.ProtocolHysteria2,
		IsFullMaskCapable: true,
		Outbound: &config.OutboundConfig{
			Host:         host,
			Port:         port,
			SNI:          items["sni"],
			Obfs:         items["obfs"],
			ObfsPassword: items["obfs-password"],
			Transport:    "quic",
		},
		RawConfig: raw,
	}, nil
}

func parseWireGuard(raw string) (*ImportedProfile, error) {
	values := make(map[string]string)
	normalized := strings.ReplaceAll(raw, "\r\n", "\n")
	for _, line := range strings.Split(normalized, "\n") {
		clean := strings.TrimSpace(line)
		if clean == "" || strings.HasPrefix(clean, "#") || strings.HasPrefix(clean, ";") || strings.HasPrefix(clean, "[") {
			continue
		}
		key, val, ok := strings.Cut(clean, "=")
		if !ok {
			continue
		}
		k := strings.ToLower(strings.TrimSpace(key))
		v := strings.TrimSpace(val)
		switch k {
		case "preup", "postup", "predown", "postdown":
			return nil, fmt.Errorf("%w: %s", ErrUnsafeDirective, k)
		}
		if k != "" {
			values[k] = v
		}
	}

	if values["privatekey"] == "" {
		return nil, fmt.Errorf("%w: PrivateKey", ErrMissingField)
	}
	if values["publickey"] == "" {
		return nil, fmt.Errorf("%w: PublicKey", ErrMissingField)
	}
	endpoint := values["endpoint"]
	if endpoint == "" {
		return nil, fmt.Errorf("%w: Endpoint", ErrMissingField)
	}

	host, port, err := splitHostPortDefault(endpoint, 51820)
	if err != nil || !isValidRemoteHost(host) {
		return nil, fmt.Errorf("%w: valid Endpoint", ErrMissingField)
	}

	return &ImportedProfile{
		ID:                newProfileID(),
		Name:              "WireGuard · " + host,
		Host:              host,
		Port:              port,
		Protocol:          config.ProtocolWireGuard,
		IsFullMaskCapable: false,
		Outbound: &config.OutboundConfig{
			Host:      host,
			Port:      port,
			PublicKey: values["publickey"],
			Endpoint:  endpoint,
			Transport: "udp",
		},
		RawConfig: raw,
	}, nil
}

func looksLikeOpenVPN(raw string) bool {
	hasClient := false
	hasRemote := false
	normalized := strings.ReplaceAll(raw, "\r\n", "\n")
	for _, line := range strings.Split(normalized, "\n") {
		clean := strings.TrimSpace(line)
		if clean == "" || strings.HasPrefix(clean, "#") || strings.HasPrefix(clean, ";") {
			continue
		}
		fields := strings.Fields(clean)
		if len(fields) == 0 {
			continue
		}
		directive := strings.ToLower(fields[0])
		if directive == "client" || directive == "tls-client" {
			hasClient = true
		}
		if directive == "remote" && len(fields) >= 2 {
			hasRemote = true
		}
	}
	return hasClient && hasRemote
}

func parseOpenVPN(raw string) (*ImportedProfile, error) {
	var (
		host      string
		port      = 1194
		transport = "udp"
	)
	normalized := strings.ReplaceAll(raw, "\r\n", "\n")
	for _, line := range strings.Split(normalized, "\n") {
		clean := strings.TrimSpace(line)
		if clean == "" || strings.HasPrefix(clean, "#") || strings.HasPrefix(clean, ";") {
			continue
		}
		fields := strings.Fields(clean)
		if len(fields) == 0 {
			continue
		}
		directive := strings.ToLower(fields[0])
		switch directive {
		case "remote":
			if len(fields) < 2 {
				return nil, fmt.Errorf("%w: remote host", ErrMissingField)
			}
			candidate := strings.Trim(fields[1], "\"'")
			if !isValidRemoteHost(candidate) {
				return nil, fmt.Errorf("%w: %s", ErrInvalidHost, candidate)
			}
			parsedPort := 1194
			if len(fields) >= 3 {
				p, err := strconv.Atoi(fields[2])
				if err != nil || p < 1 || p > 65535 {
					return nil, fmt.Errorf("%w: valid remote port", ErrMissingField)
				}
				parsedPort = p
			}
			if host == "" {
				host = candidate
				port = parsedPort
			}
		case "proto":
			if len(fields) >= 2 {
				p := strings.ToLower(fields[1])
				if strings.HasPrefix(p, "tcp") {
					transport = "tcp"
				} else if strings.HasPrefix(p, "udp") {
					transport = "udp"
				}
			}
		case "script-security", "up", "down", "route-up", "route-pre-down", "ipchange",
			"client-connect", "client-disconnect", "tls-verify",
			"auth-user-pass-verify", "learn-address", "plugin", "management":
			return nil, fmt.Errorf("%w: %s", ErrUnsafeDirective, directive)
		}
	}
	if host == "" {
		return nil, fmt.Errorf("%w: remote host", ErrMissingField)
	}

	return &ImportedProfile{
		ID:                newProfileID(),
		Name:              "OpenVPN · " + host,
		Host:              host,
		Port:              port,
		Protocol:          config.ProtocolOpenVPN,
		IsFullMaskCapable: false,
		Outbound: &config.OutboundConfig{
			Host:      host,
			Port:      port,
			Transport: transport,
		},
		RawConfig: raw,
	}, nil
}

func lowerQueryMap(q url.Values) map[string]string {
	out := make(map[string]string, len(q))
	for k, vals := range q {
		if len(vals) > 0 {
			out[strings.ToLower(k)] = vals[len(vals)-1]
		}
	}
	return out
}

func parsePortOrDefault(portStr string, fallback int) (int, error) {
	if portStr == "" {
		return fallback, nil
	}
	p, err := strconv.Atoi(portStr)
	if err != nil || p < 1 || p > 65535 {
		return 0, errors.New("port out of range")
	}
	return p, nil
}

func splitHostPortDefault(endpoint string, defaultPort int) (string, int, error) {
	if h, pStr, err := net.SplitHostPort(endpoint); err == nil {
		if pStr == "" {
			return "", 0, errors.New("empty port")
		}
		p, err := parsePortOrDefault(pStr, defaultPort)
		if err != nil {
			return "", 0, err
		}
		return strings.Trim(h, "[]"), p, nil
	}
	trimmed := strings.Trim(endpoint, "[]")
	if trimmed == "" || strings.Contains(trimmed, ":") {
		if _, err := netip.ParseAddr(trimmed); err != nil {
			return "", 0, errors.New("invalid endpoint")
		}
	}
	return trimmed, defaultPort, nil
}

// isValidRemoteHost validates host syntax and rejects loopback, unspecified,
// and link-local targets (127.0.0.0/8, 0.0.0.0, ::, ::1, 169.254.0.0/16,
// fe80::/10, localhost) to prevent SSRF via imported configurations.
func isValidRemoteHost(host string) bool {
	if host == "" || len(host) > 253 {
		return false
	}
	for i := 0; i < len(host); i++ {
		c := host[i]
		if c <= 0x20 || c >= 0x7f {
			return false
		}
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		if ip.Is4In6() {
			ip = ip.Unmap()
		}
		if ip.Is4() && ip.As4()[0] == 0 {
			return false
		}
		if ip.IsLoopback() || ip.IsUnspecified() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() {
			return false
		}
		return true
	}
	clean := strings.ToLower(strings.TrimSuffix(host, "."))
	if clean == "" || clean == "localhost" || strings.HasSuffix(clean, ".localhost") {
		return false
	}
	for _, label := range strings.Split(clean, ".") {
		if len(label) == 0 || len(label) > 63 {
			return false
		}
		if label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for i := 0; i < len(label); i++ {
			c := label[i]
			ok := (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'
			if !ok {
				return false
			}
		}
	}
	return true
}

func cleanFragment(fragment string) string {
	if fragment == "" {
		return ""
	}
	decoded, err := url.PathUnescape(fragment)
	if err != nil {
		decoded = fragment
	}
	decoded = strings.ReplaceAll(decoded, "-", " ")
	decoded = strings.ReplaceAll(decoded, "_", " ")
	return strings.TrimSpace(decoded)
}

func newProfileID() string {
	var b [4]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "custom-00000000"
	}
	return "custom-" + hex.EncodeToString(b[:])
}
