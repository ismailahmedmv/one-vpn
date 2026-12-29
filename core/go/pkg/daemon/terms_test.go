package daemon

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

func postJSON(t *testing.T, d *Daemon, path, body string) (int, map[string]any) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "http://127.0.0.1"+path, strings.NewReader(body))
	rec := httptest.NewRecorder()
	d.Handler().ServeHTTP(rec, req)
	var out map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	return rec.Code, out
}

func TestFreshInstallConnectsAfterTermsAreAccepted(t *testing.T) {
	d := newUnregisteredEngineDaemon(t, true)
	registration := filepath.Join(d.opts.StateDir, "usque-config.json")

	code, out := postJSON(t, d, "/api/mode", `{"mode":"speed"}`)
	if code != http.StatusConflict || out["code"] != termsRequiredCode {
		t.Fatalf("expected a request to accept the terms, got %d %v", code, out)
	}
	if _, err := os.Stat(registration); !os.IsNotExist(err) {
		t.Fatalf("the device was registered before the terms were accepted: %v", err)
	}
	// The user asked for protection and does not have it yet.
	target, assertUntouched := newUntouchedTarget(t)
	if got := httpProxyStatus(t, d.ProxyAddr(), http.MethodConnect, target); got == http.StatusOK {
		t.Fatal("LEAK: traffic went out while the terms were not accepted")
	}
	assertUntouched()

	if code, _ := postJSON(t, d, "/api/cloudflare-terms", `{"accepted":"2000-01-01"}`); code != http.StatusBadRequest {
		t.Fatalf("an old version of the terms was accepted: %d", code)
	}
	if code, out := postJSON(t, d, "/api/cloudflare-terms", `{"accepted":"`+CloudflareTermsVersion+`"}`); code != http.StatusOK {
		t.Fatalf("could not accept the terms: %d %v", code, out)
	}
	code, out = postJSON(t, d, "/api/mode", `{"mode":"speed"}`)
	if code != http.StatusOK || out["connected"] != true {
		t.Fatalf("a fresh install did not connect: %d %v", code, out)
	}

	info, err := os.Stat(registration)
	if err != nil {
		t.Fatal(err)
	}
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Fatalf("the private key can be read by others: %v", info.Mode())
	}
	left, _ := filepath.Glob(filepath.Join(d.opts.StateDir, "register-*"))
	if len(left) != 0 {
		t.Fatalf("temporary registration left behind: %v", left)
	}
	status, _ := json.Marshal(d.Status())
	if strings.Contains(string(status), testSecret) {
		t.Fatal("the status shows the private key")
	}

	// The answer and the registration are used again after a restart.
	t.Setenv(helperRegisterFailsEnv, "1")
	restarted := newStoredDaemon(t, d.opts.StateDir)
	if restarted.acceptedTerms != CloudflareTermsVersion {
		t.Fatal("the answer was not saved")
	}
	if _, err := d.SetMode(context.Background(), config.ModeSpeed); err != nil {
		t.Fatalf("a registered device registered again: %v", err)
	}
}

func TestFailedRegistrationIsReportedAndBlocks(t *testing.T) {
	d := newHelperEngineDaemon(t, false)
	t.Setenv(helperRegisterFailsEnv, "1")

	_, err := d.SetMode(context.Background(), config.ModeSpeed)
	if err == nil || !strings.Contains(err.Error(), "made-up reason") {
		t.Fatalf("expected the reason, got %v", err)
	}
	target, assertUntouched := newUntouchedTarget(t)
	if got := httpProxyStatus(t, d.ProxyAddr(), http.MethodConnect, target); got == http.StatusOK {
		t.Fatal("LEAK: traffic went out after a failed registration")
	}
	assertUntouched()
}

func TestNewerTermsNeedANewAnswer(t *testing.T) {
	d := newHelperEngineDaemon(t, true)
	if _, err := d.SetMode(context.Background(), config.ModeSpeed); err != nil {
		t.Fatal(err)
	}
	d.mu.Lock()
	d.acceptedTerms = "2000-01-01"
	d.mu.Unlock()
	if _, err := d.SetMode(context.Background(), config.ModeSpeed); !errors.Is(err, failover.ErrCloudflareTermsRequired) {
		t.Fatalf("expected a new request to accept the terms, got %v", err)
	}
}

func TestConsoleShowsTheSameTermsVersion(t *testing.T) {
	page, err := embeddedUI.ReadFile("ui/index.html")
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`CLOUDFLARE_TERMS_VERSION = "` + CloudflareTermsVersion + `"`, CloudflareTermsURL} {
		if !strings.Contains(string(page), want) {
			t.Fatalf("the console lacks %s", want)
		}
	}
}
