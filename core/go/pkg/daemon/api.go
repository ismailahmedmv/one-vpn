package daemon

import (
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

const maxRequestBodyBytes = 128 * 1024

// SettingsPatch carries optional partial updates for POST /api/settings.
type SettingsPatch struct {
	ServerID              *string   `json:"serverId,omitempty"`
	PreferredProtocol     *string   `json:"preferredProtocol,omitempty"`
	DNSProvider           *string   `json:"dnsProvider,omitempty"`
	KillSwitch            *bool     `json:"killSwitch,omitempty"`
	PostQuantum           *bool     `json:"postQuantum,omitempty"`
	TrafficPadding        *bool     `json:"trafficPadding,omitempty"`
	BlockAds              *bool     `json:"blockAds,omitempty"`
	BlockTrackers         *bool     `json:"blockTrackers,omitempty"`
	MultiHop              *bool     `json:"multiHop,omitempty"`
	TLSFragmentation      *bool     `json:"tlsFragmentation,omitempty"`
	AutoHotSwap           *bool     `json:"autoHotSwap,omitempty"`
	SplitMode             *string   `json:"splitMode,omitempty"`
	RegionalDirectBypass  *bool     `json:"regionalDirectBypass,omitempty"`
	LANBypass             *bool     `json:"lanBypass,omitempty"`
	SelectedAppIDs        *[]string `json:"selectedAppIds,omitempty"`
	CustomRules           *[]string `json:"customRules,omitempty"`
	RegenerateAnonymousID *bool     `json:"regenerateAnonymousId,omitempty"`
	RemoveProfileID       *string   `json:"removeProfileId,omitempty"`
}

type modeRequest struct {
	Mode     string `json:"mode"`
	ServerID string `json:"serverId,omitempty"`
}

type termsRequest struct {
	Accepted string `json:"accepted"`
}

type importRequest struct {
	Config string `json:"config"`
}

// Handler returns the loopback HTTP handler for the Control API and optional Desktop UI.
func (d *Daemon) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "no-referrer")

		if !isAllowedHostHeader(r.Host) {
			writeJSONError(w, http.StatusForbidden, "host not allowed")
			return
		}

		origin := strings.TrimSpace(r.Header.Get("Origin"))
		if origin != "" {
			if !isAllowedOrigin(origin) {
				writeJSONError(w, http.StatusForbidden, "origin not allowed")
				return
			}
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Vary", "Origin")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
		}

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		switch r.URL.Path {
		case "/api/status":
			if r.Method != http.MethodGet {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			writeJSON(w, http.StatusOK, d.Status())

		case "/api/mode":
			if r.Method != http.MethodPost {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			d.handlePostMode(w, r)

		case "/api/settings":
			if r.Method != http.MethodPost {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			d.handlePostSettings(w, r)

		case "/api/import":
			if r.Method != http.MethodPost {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			d.handlePostImport(w, r)

		case "/api/cloudflare-terms":
			if r.Method != http.MethodPost {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			d.handlePostTerms(w, r)

		case "/", "/index.html":
			if !d.opts.ServeUI {
				writeJSONError(w, http.StatusNotFound, "desktop UI disabled (start with --ui)")
				return
			}
			if r.Method != http.MethodGet && r.Method != http.MethodHead {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			d.handleDesktopUI(w, r)

		default:
			writeJSONError(w, http.StatusNotFound, "not found")
		}
	})
}

func (d *Daemon) handlePostMode(w http.ResponseWriter, r *http.Request) {
	var req modeRequest
	if err := decodeJSONBody(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	if req.ServerID != "" {
		sid := req.ServerID
		if _, err := d.UpdateSettings(r.Context(), SettingsPatch{ServerID: &sid}); err != nil {
			writeError(w, http.StatusBadRequest, err)
			return
		}
	}
	parsed, err := config.ParseMasterMode(req.Mode)
	if err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	status, err := d.SetMode(r.Context(), parsed)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (d *Daemon) handlePostSettings(w http.ResponseWriter, r *http.Request) {
	var patch SettingsPatch
	if err := decodeJSONBody(w, r, &patch); err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	status, err := d.UpdateSettings(r.Context(), patch)
	if err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (d *Daemon) handlePostTerms(w http.ResponseWriter, r *http.Request) {
	var req termsRequest
	if err := decodeJSONBody(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	if err := d.AcceptCloudflareTerms(req.Accepted); err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, d.Status())
}

func (d *Daemon) handlePostImport(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxRequestBodyBytes)
	ct := strings.ToLower(strings.TrimSpace(r.Header.Get("Content-Type")))

	var rawConfig string
	if strings.HasPrefix(ct, "text/plain") {
		data, err := io.ReadAll(r.Body)
		if err != nil {
			writeJSONError(w, http.StatusBadRequest, "failed to read request body")
			return
		}
		rawConfig = string(data)
	} else {
		var req importRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		rawConfig = req.Config
	}

	prof, status, err := d.ImportProfile(rawConfig)
	if err != nil {
		writeError(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"profile": prof,
		"status":  status,
	})
}

func (d *Daemon) handleDesktopUI(w http.ResponseWriter, r *http.Request) {
	var content []byte
	var err error
	if d.opts.UIDir != "" {
		content, err = os.ReadFile(filepath.Join(d.opts.UIDir, "index.html"))
	}
	if len(content) == 0 || err != nil {
		content, err = embeddedUI.ReadFile("ui/index.html")
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, "embedded UI unavailable")
			return
		}
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self' http://127.0.0.1:* http://localhost:*; frame-ancestors 'none'")
	w.WriteHeader(http.StatusOK)
	if r.Method != http.MethodHead {
		_, _ = w.Write(content)
	}
}

// isAllowedHostHeader blocks DNS rebinding attacks by requiring the HTTP Host
// header to strictly name loopback (127.0.0.0/8, ::1, unmapped ::ffff:127.*,
// or localhost) with an optional port.
func isAllowedHostHeader(rawHost string) bool {
	trimmed := strings.TrimSpace(rawHost)
	if trimmed == "" {
		return false
	}
	host := trimmed
	if h, p, err := net.SplitHostPort(trimmed); err == nil {
		if p == "" {
			return false
		}
		host = h
	}
	clean := strings.ToLower(strings.TrimSuffix(strings.Trim(host, "[]"), "."))
	if clean == "localhost" {
		return true
	}
	ip, err := netip.ParseAddr(clean)
	if err != nil {
		return false
	}
	if ip.Is4In6() {
		ip = ip.Unmap()
	}
	return ip.IsLoopback()
}

// isAllowedOrigin permits strictly localhost / loopback origins and MV3 browser
// extension origins (Chrome/Edge/Brave/Firefox) while rejecting arbitrary web origins.
func isAllowedOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
		return false
	}
	switch strings.ToLower(u.Scheme) {
	case "chrome-extension", "moz-extension":
		return u.Host != "" && !strings.ContainsAny(u.Host, "/\\@")
	case "http":
		host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
		if host == "localhost" {
			return true
		}
		ip, err := netip.ParseAddr(host)
		if err != nil {
			return false
		}
		if ip.Is4In6() {
			ip = ip.Unmap()
		}
		return ip.IsLoopback()
	default:
		return false
	}
}

func decodeJSONBody(w http.ResponseWriter, r *http.Request, dst any) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxRequestBodyBytes)
	dec := json.NewDecoder(r.Body)
	if err := dec.Decode(dst); err != nil {
		return errors.New("invalid JSON payload")
	}
	return nil
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

// termsRequiredCode tells the console to show Cloudflare's terms.
const termsRequiredCode = "cloudflare-terms"

func writeError(w http.ResponseWriter, status int, err error) {
	if errors.Is(err, failover.ErrCloudflareTermsRequired) {
		writeJSON(w, http.StatusConflict, map[string]string{"error": err.Error(), "code": termsRequiredCode})
		return
	}
	writeJSONError(w, status, err.Error())
}

func writeJSONError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
