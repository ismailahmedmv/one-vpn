package onevpncore

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

var (
	defaultFallbackDNS = []string{"1.1.1.1", "1.0.0.1", "8.8.8.8"}
	androidNetMu       sync.Mutex
	androidDNSList     = append([]string(nil), defaultFallbackDNS...)
	androidDNSIndex    atomic.Uint32
	androidNetInited   atomic.Bool
)

func init() {
	if runtime.GOOS == "android" {
		ConfigureAndroidNet("")
	}
}

// ConfigureAndroidNet sets the DNS server list (comma-separated IP literals)
// and Android system CA certificate pool used by Go's net.DefaultResolver and
// http.DefaultTransport. On non-Android platforms this is a safe no-op.
func ConfigureAndroidNet(dnsCSV string) {
	servers := parseDNSServers(dnsCSV)
	androidNetMu.Lock()
	androidDNSList = servers
	androidNetMu.Unlock()

	if runtime.GOOS != "android" {
		return
	}
	applyAndroidNetConfig()
	androidNetInited.Store(true)
}

func ensureAndroidNetReady() {
	if runtime.GOOS != "android" {
		return
	}
	if !androidNetInited.Load() {
		ConfigureAndroidNet("")
	}
}

func parseDNSServers(dnsCSV string) []string {
	var out []string
	seen := make(map[string]struct{})
	for _, part := range strings.Split(dnsCSV, ",") {
		raw := strings.TrimSpace(part)
		if raw == "" {
			continue
		}
		if ip := net.ParseIP(raw); ip != nil {
			norm := ip.String()
			if _, ok := seen[norm]; !ok {
				seen[norm] = struct{}{}
				out = append(out, norm)
			}
		}
	}
	if len(out) == 0 {
		return append([]string(nil), defaultFallbackDNS...)
	}
	return out
}

func pickDNSServer() string {
	androidNetMu.Lock()
	servers := androidDNSList
	androidNetMu.Unlock()
	if len(servers) == 0 {
		return defaultFallbackDNS[0]
	}
	idx := androidDNSIndex.Add(1) - 1
	return servers[int(idx)%len(servers)]
}

func applyAndroidNetConfig() {
	resolver := &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			d := net.Dialer{Timeout: 3 * time.Second}
			target := net.JoinHostPort(pickDNSServer(), "53")
			if network != "tcp" && network != "tcp4" && network != "tcp6" {
				network = "udp"
			}
			return d.DialContext(ctx, network, target)
		},
	}
	net.DefaultResolver = resolver

	pool := loadAndroidRootCAs()
	if tr, ok := http.DefaultTransport.(*http.Transport); ok {
		cloned := tr.Clone()
		dialer := &net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
			Resolver:  resolver,
		}
		cloned.DialContext = dialer.DialContext
		if pool != nil {
			if cloned.TLSClientConfig == nil {
				cloned.TLSClientConfig = &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS12}
			} else {
				tlsCopy := cloned.TLSClientConfig.Clone()
				tlsCopy.RootCAs = pool
				cloned.TLSClientConfig = tlsCopy
			}
		}
		http.DefaultTransport = cloned
	}
}

func loadAndroidRootCAs() *x509.CertPool {
	pool, err := x509.SystemCertPool()
	if err != nil || pool == nil {
		pool = x509.NewCertPool()
	}
	certDirs := []string{
		"/apex/com.android.conscrypt/cacerts",
		"/system/etc/security/cacerts",
	}
	for _, dir := range certDirs {
		entries, readErr := os.ReadDir(dir)
		if readErr != nil {
			continue
		}
		for _, entry := range entries {
			if entry.IsDir() {
				continue
			}
			pemBytes, fileErr := os.ReadFile(filepath.Join(dir, entry.Name()))
			if fileErr == nil && len(pemBytes) > 0 {
				pool.AppendCertsFromPEM(pemBytes)
			}
		}
	}
	return pool
}
