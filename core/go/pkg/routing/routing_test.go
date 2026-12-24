package routing

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

func TestEmbeddedListsAndBlockingParity(t *testing.T) {
	rules, err := LoadEmbedded()
	if err != nil {
		t.Fatalf("LoadEmbedded failed: %v", err)
	}
	if rules.RegionalDirectCount() < 50 {
		t.Fatalf("expected >= 50 regional direct domains, got %d", rules.RegionalDirectCount())
	}
	if rules.AdDomainCount() < 70 {
		t.Fatalf("expected >= 70 ad domains, got %d", rules.AdDomainCount())
	}
	if rules.TrackerDomainCount() < 60 {
		t.Fatalf("expected >= 60 tracker domains, got %d", rules.TrackerDomainCount())
	}

	if rules.ShouldBlockDomain("ads.doubleclick.net", false, false) {
		t.Fatal("expected ad domain allowed when both toggles are off")
	}
	if !rules.ShouldBlockDomain("ads.doubleclick.net", true, false) {
		t.Fatal("expected ads.doubleclick.net blocked when blockAds=true")
	}
	if rules.ShouldBlockDomain("ads.doubleclick.net", false, true) {
		t.Fatal("expected ad domain not blocked when only blockTrackers=true")
	}
	if !rules.ShouldBlockDomain("www.google-analytics.com", false, true) {
		t.Fatal("expected www.google-analytics.com blocked when blockTrackers=true")
	}
	if rules.ShouldBlockDomain("example.org", true, true) {
		t.Fatal("expected example.org allowed even with both filters on")
	}
	if rules.ShouldBlockDomain("notdoubleclick.net", true, true) {
		t.Fatal("suffix match must require label boundary")
	}
}

func TestShouldBypassParity(t *testing.T) {
	rules, err := LoadEmbedded()
	if err != nil {
		t.Fatalf("LoadEmbedded failed: %v", err)
	}

	if !rules.ShouldBypass("pay.alipay.com", BypassOptions{
		Profile:               config.ProfileFullMask,
		RegionalDirectEnabled: true,
	}) {
		t.Fatal("expected pay.alipay.com bypassed in Full Mask")
	}
	if !rules.ShouldBypass("sub.example.cn", BypassOptions{
		Profile:               config.ProfileFullMask,
		RegionalDirectEnabled: true,
	}) {
		t.Fatal("expected sub.example.cn bypassed in Full Mask")
	}
	if rules.ShouldBypass("pay.alipay.com", BypassOptions{
		Profile:               config.ProfileFullSpeed,
		RegionalDirectEnabled: true,
	}) {
		t.Fatal("expected pay.alipay.com NOT bypassed in Full Speed")
	}
	if rules.ShouldBypass("google.com", BypassOptions{
		Profile:               config.ProfileFullMask,
		RegionalDirectEnabled: true,
	}) {
		t.Fatal("expected google.com NOT bypassed in Full Mask")
	}
	if !rules.ShouldBypass("www.youtube.com", BypassOptions{
		Profile:        config.ProfileFullMask,
		SelectedAppIDs: []string{"youtube"},
		SplitMode:      config.SplitModeExclude,
	}) {
		t.Fatal("expected youtube excluded in exclude split mode")
	}
	if rules.ShouldBypass("www.youtube.com", BypassOptions{
		Profile:        config.ProfileFullMask,
		SelectedAppIDs: []string{"youtube"},
		SplitMode:      config.SplitModeInclude,
	}) {
		t.Fatal("expected youtube tunneled (not bypassed) in include split mode")
	}
	if !rules.ShouldBypass("example.org", BypassOptions{
		Profile:        config.ProfileFullMask,
		SelectedAppIDs: []string{"youtube"},
		SplitMode:      config.SplitModeInclude,
	}) {
		t.Fatal("expected non-selected domain bypassed in include split mode")
	}
	if !rules.ShouldBypass("192.168.10.42", BypassOptions{
		Profile:     config.ProfileFullSpeed,
		CustomRules: []string{"192.168.10.0/24"},
		SplitMode:   config.SplitModeExclude,
	}) {
		t.Fatal("expected custom CIDR rule to match IPv4 host")
	}
	if !rules.ShouldBypass("192.168.1.50", BypassOptions{
		Profile:   config.ProfileFullMask,
		LANBypass: true,
	}) {
		t.Fatal("expected LAN IPv4 bypassed when LANBypass=true")
	}
}

func TestIsPrivateIPv4AndIPv6(t *testing.T) {
	privateIPs := []string{
		"192.168.1.1",
		"10.0.0.5",
		"172.16.0.1",
		"172.31.255.254",
		"100.64.0.1",
		"100.127.255.1",
		"127.0.0.1",
		"169.254.1.1",
	}
	for _, ip := range privateIPs {
		if !IsPrivateIPv4(ip) {
			t.Fatalf("IsPrivateIPv4(%q) = false, want true", ip)
		}
	}

	publicOrInvalid := []string{
		"1.1.1.1",
		"8.8.8.8",
		"172.15.255.255",
		"172.32.0.1",
		"100.63.255.255",
		"100.128.0.1",
		"example.com",
		"999.1.1.1",
	}
	for _, ip := range publicOrInvalid {
		if IsPrivateIPv4(ip) {
			t.Fatalf("IsPrivateIPv4(%q) = true, want false", ip)
		}
	}

	if !IsPrivateIP("::1") || !IsPrivateIP("fe80::1") || !IsPrivateIP("fd00::1") {
		t.Fatal("expected private/loopback IPv6 addresses detected")
	}
	if IsPrivateIP("2606:4700:4700::1111") {
		t.Fatal("expected public IPv6 not marked private")
	}
}

func TestLoadFromFilesAndCatalogParity(t *testing.T) {
	dir := t.TempDir()
	regPath := filepath.Join(dir, "regional.txt")
	adPath := filepath.Join(dir, "ads.txt")
	trPath := filepath.Join(dir, "trackers.txt")

	if err := os.WriteFile(regPath, []byte("# comment\nexample.cn\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(adPath, []byte("ads.test\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(trPath, []byte("track.test\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	r, err := LoadFromFiles(regPath, adPath, trPath)
	if err != nil {
		t.Fatalf("LoadFromFiles failed: %v", err)
	}
	if !r.ShouldBlockDomain("sub.ads.test", true, false) {
		t.Fatal("expected file-loaded ad domain blocked")
	}
	if !r.ShouldBlockDomain("pixel.track.test", false, true) {
		t.Fatal("expected file-loaded tracker domain blocked")
	}

	cat, err := LoadEmbeddedCatalog()
	if err != nil {
		t.Fatalf("LoadEmbeddedCatalog failed: %v", err)
	}
	if len(cat.Servers) < 4 {
		t.Fatalf("expected >= 4 zero-server routes, got %d", len(cat.Servers))
	}
	if cat.RouteByID("auto-stealth-cn") == nil {
		t.Fatal("expected auto-stealth-cn route in embedded catalog")
	}

	// Verify parity with iOS Resources when running inside the full monorepo.
	iosDomainsPath := filepath.Join("..", "..", "..", "..", "ios", "OneVPN", "Resources", "regional-direct-domains.txt")
	if iosData, err := os.ReadFile(iosDomainsPath); err == nil {
		coreData, err := embeddedLists.ReadFile("lists/regional-direct-domains.txt")
		if err != nil {
			t.Fatal(err)
		}
		if normalizeLF(string(iosData)) != normalizeLF(string(coreData)) {
			t.Fatal("core/go regional-direct-domains.txt diverged from ios/OneVPN/Resources/")
		}
	}
}

func normalizeLF(s string) string {
	return strings.ReplaceAll(s, "\r\n", "\n")
}

func BenchmarkShouldBlockDomain(b *testing.B) {
	rules, err := LoadEmbedded()
	if err != nil {
		b.Fatal(err)
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_ = rules.ShouldBlockDomain("sub.ads.doubleclick.net", true, true)
		_ = rules.ShouldBlockDomain("www.example.org", true, true)
	}
}

func BenchmarkShouldBypass(b *testing.B) {
	rules, err := LoadEmbedded()
	if err != nil {
		b.Fatal(err)
	}
	opts := BypassOptions{
		Profile:               config.ProfileFullMask,
		RegionalDirectEnabled: true,
		LANBypass:             true,
		SelectedAppIDs:        DefaultExcludedAppIDs(),
		SplitMode:             config.SplitModeExclude,
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_ = rules.ShouldBypass("pay.alipay.com", opts)
		_ = rules.ShouldBypass("www.example.org", opts)
	}
}
