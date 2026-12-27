package daemon

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

const testSecret = "made-up-secret"

// savedByFormat1 is a state file with every setting changed from its default,
// written out by hand. When a test that uses it fails, migrate the old data in
// store.go; never edit it. "plain:" is accepted on every platform.
const savedByFormat1 = `{
  "version": 1,
  "anonymousId": "1111 2222 3333 4444",
  "settings": {
    "serverId": "saved-1",
    "preferredProtocol": "wireguard",
    "dnsProvider": "quad9-doh",
    "killSwitch": false,
    "postQuantum": false,
    "trafficPadding": true,
    "blockAds": true,
    "blockTrackers": true,
    "multiHop": true,
    "tlsFragmentation": false,
    "autoHotSwap": false,
    "splitMode": "include",
    "regionalDirectBypass": true,
    "lanBypass": false,
    "selectedAppIds": ["youtube"],
    "customRules": ["example.org", "10.1.0.0/16"]
  },
  "profiles": [
    {"id": "saved-1", "config": "plain:hy2://made-up-secret@hy.example:8443#Work"}
  ]
}`

func newStoredDaemon(t *testing.T, dir string) *Daemon {
	t.Helper()
	d, err := New(Options{ControlAddr: "127.0.0.1:0", ProxyAddr: "127.0.0.1:0", StateDir: dir})
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func writeState(t *testing.T, dir, content string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, stateFileName), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func assertFormat1Kept(t *testing.T, d *Daemon) {
	t.Helper()
	status := d.Status()
	if status.StorageWarning != "" {
		t.Fatalf("unexpected warning: %s", status.StorageWarning)
	}
	if status.AnonymousID != "1111 2222 3333 4444" {
		t.Fatalf("anonymous ID changed: %s", status.AnonymousID)
	}

	want := config.Default()
	want.ServerID = "saved-1"
	want.Protocol = config.ProtocolWireGuard
	want.DNS = config.DNSConfig{Provider: config.DNSQuad9DoH, Endpoint: config.DNSQuad9DoH.Endpoint()}
	want.KillSwitch = false
	want.PostQuantum = false
	want.TrafficPadding = true
	want.BlockAds = true
	want.BlockTrackers = true
	want.MultiHop.Enabled = true
	want.Tactics.TLSFragment = false
	want.Tactics.AutoHotSwapOnNetworkChange = false
	want.Routing.SplitMode = config.SplitModeInclude
	want.Routing.BypassRegionalDirect = true
	want.Routing.BypassLAN = false
	want.Routing.SelectedAppIDs = []string{"youtube"}
	want.Routing.CustomRules = []string{"example.org", "10.1.0.0/16"}
	if !reflect.DeepEqual(status.Settings, want) {
		t.Fatalf("settings changed:\n got %+v\nwant %+v", status.Settings, want)
	}

	if len(d.customProfiles) != 1 {
		t.Fatalf("expected 1 profile, got %d", len(d.customProfiles))
	}
	p := d.customProfiles[0]
	if p.ID != "saved-1" || p.Name != "Work" || p.Host != "hy.example" || p.Port != 8443 ||
		p.RawConfig != "hy2://"+testSecret+"@hy.example:8443#Work" {
		t.Fatalf("profile changed: %+v", p)
	}
}

func TestUpdateKeepsSavedState(t *testing.T) {
	dir := t.TempDir()
	writeState(t, dir, savedByFormat1)

	d := newStoredDaemon(t, dir)
	assertFormat1Kept(t, d)

	// Written again by this version, then read on the next start.
	d.saveState()
	assertFormat1Kept(t, newStoredDaemon(t, dir))
}

func TestChangesSurviveRestart(t *testing.T) {
	ctx := context.Background()
	dir := filepath.Join(t.TempDir(), "not", "created", "yet")
	d := newStoredDaemon(t, dir)
	startTestDaemon(t, d)
	firstID := d.Status().AnonymousID

	prof, _, err := d.ImportProfile("hy2://" + testSecret + "@hy.example:8443#Work")
	if err != nil {
		t.Fatal(err)
	}
	blockAds, noRules := true, []string{}
	if _, err := d.UpdateSettings(ctx, SettingsPatch{BlockAds: &blockAds}); err != nil {
		t.Fatal(err)
	}
	if _, err := d.UpdateSettings(ctx, SettingsPatch{CustomRules: &noRules}); err != nil {
		t.Fatal(err)
	}

	data, err := os.ReadFile(filepath.Join(dir, stateFileName))
	if err != nil {
		t.Fatal(err)
	}
	if runtime.GOOS == "windows" {
		if strings.Contains(string(data), testSecret) {
			t.Fatal("the profile was stored without encryption")
		}
	} else {
		for path, want := range map[string]os.FileMode{dir: 0o700, filepath.Join(dir, stateFileName): 0o600} {
			info, err := os.Stat(path)
			if err != nil {
				t.Fatal(err)
			}
			if got := info.Mode().Perm(); got != want {
				t.Fatalf("%s: expected permissions %o, got %o", path, want, got)
			}
		}
	}
	if strings.Contains(string(data), "killSwitch") {
		t.Fatal("saved a setting that the user never changed")
	}

	again := newStoredDaemon(t, dir)
	status := again.Status()
	if status.AnonymousID != firstID || !status.Settings.BlockAds || len(status.Settings.Routing.CustomRules) != 0 {
		t.Fatalf("changes were lost: %+v", status.Settings)
	}
	if status.ActiveRouteID != prof.ID || len(status.CustomProfiles) != 1 || again.cfg.Outbound == nil {
		t.Fatalf("imported profile was lost: %+v", status.CustomProfiles)
	}

	if _, err := again.UpdateSettings(ctx, SettingsPatch{RemoveProfileID: &prof.ID}); err != nil {
		t.Fatal(err)
	}
	status = newStoredDaemon(t, dir).Status()
	if len(status.CustomProfiles) != 0 || status.ActiveRouteID != config.Default().ServerID {
		t.Fatalf("removed profile came back: %+v", status.CustomProfiles)
	}
}

func TestDamagedStateIsKeptAside(t *testing.T) {
	cases := map[string]string{
		"cut off":              savedByFormat1[:200],
		"from a newer version": `{"version": 99}`,
		"unreadable profile":   strings.Replace(savedByFormat1, "plain:", "other:", 1),
	}
	for name, content := range cases {
		t.Run(name, func(t *testing.T) {
			dir := t.TempDir()
			writeState(t, dir, content)
			d := newStoredDaemon(t, dir)
			startTestDaemon(t, d)
			if d.Status().StorageWarning == "" {
				t.Fatal("expected a warning")
			}
			if d.Status().ActiveRouteID != config.Default().ServerID {
				t.Fatal("expected the default route")
			}
			kept, err := os.ReadFile(filepath.Join(dir, unreadableFileName))
			if err != nil || string(kept) != content {
				t.Fatalf("the old file was not kept: %v", err)
			}
			if warning := newStoredDaemon(t, dir).Status().StorageWarning; warning != "" {
				t.Fatalf("the warning came back on the next start: %s", warning)
			}
		})
	}
}

func TestOneUnknownValueKeepsOtherSettings(t *testing.T) {
	dir := t.TempDir()
	writeState(t, dir, strings.Replace(savedByFormat1, "quad9-doh", "retired-dns", 1))
	settings := newStoredDaemon(t, dir).Status().Settings
	if settings.DNS != config.Default().DNS || !settings.BlockAds {
		t.Fatalf("expected default DNS and kept settings, got %+v", settings)
	}
}

func TestFailedSaveIsReportedAndRecovers(t *testing.T) {
	ctx := context.Background()
	blocker := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(blocker, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	d := newStoredDaemon(t, t.TempDir())
	d.opts.StateDir = filepath.Join(blocker, "onevpn")
	on := true
	status, err := d.UpdateSettings(ctx, SettingsPatch{BlockAds: &on})
	if err != nil || !status.Settings.BlockAds || status.StorageWarning == "" {
		t.Fatalf("expected the change with a warning, got %+v, %v", status.StorageWarning, err)
	}
	d.opts.StateDir = t.TempDir()
	if status, _ = d.UpdateSettings(ctx, SettingsPatch{BlockTrackers: &on}); status.StorageWarning != "" {
		t.Fatalf("warning stayed after a good save: %s", status.StorageWarning)
	}
}

// With the kill switch saved as off, a tunnel mode that cannot start must still
// not let traffic out directly, neither while it starts nor after it failed.
func TestLeakSavedKillSwitchOffAndFailedStart(t *testing.T) {
	ctx := context.Background()
	for _, mode := range []config.MasterMode{config.ModeSpeed, config.ModeMask} {
		t.Run(string(mode), func(t *testing.T) {
			dir := t.TempDir()
			writeState(t, dir, `{"version": 1, "settings": {"killSwitch": false, "lanBypass": false}}`)
			d, err := New(Options{
				ControlAddr:   "127.0.0.1:0",
				ProxyAddr:     "127.0.0.1:0",
				Registry:      failover.NewRegistry(),
				StateDir:      dir,
				RequireTunnel: true,
			})
			if err != nil {
				t.Fatal(err)
			}
			if d.Status().Settings.KillSwitch {
				t.Fatal("the saved kill switch setting was not loaded")
			}
			startTestDaemon(t, d)
			target, assertUntouched := newUntouchedTarget(t)

			refuse := func(when string) {
				t.Helper()
				if conn, err := d.dialTarget(ctx, target, false); !errors.Is(err, errNoTunnel) {
					if conn != nil {
						_ = conn.Close()
					}
					t.Fatalf("%s: expected errNoTunnel, got %v", when, err)
				}
			}
			refuse("before connecting")
			if _, err := d.SetMode(ctx, mode); err == nil {
				t.Fatal("expected the start to fail without an engine")
			}
			refuse("after a failed start")
			assertUntouched()

			// Choosing Off is the user's way to go direct again.
			if _, err := d.SetMode(ctx, config.ModeOff); err != nil {
				t.Fatal(err)
			}
			conn, err := d.dialTarget(ctx, target, false)
			if err != nil {
				t.Fatalf("Off with the kill switch off should dial directly: %v", err)
			}
			_ = conn.Close()
		})
	}
}

func TestLeakFailedStartClosesOpenDirectConnections(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	writeState(t, dir, `{"version": 1, "settings": {"killSwitch": false, "lanBypass": false}}`)
	d := newStoredDaemon(t, dir)
	startTestDaemon(t, d)
	conn, br := openTunnel(t, d, newEchoTarget(t))
	if !echoes(conn, br) {
		t.Fatal("Off with the kill switch off should connect directly")
	}
	if _, err := d.SetMode(ctx, config.ModeSpeed); err == nil {
		t.Fatal("expected the start to fail without an engine")
	}
	if echoes(conn, br) {
		t.Fatal("a direct connection stayed open after Full Speed was selected")
	}
}
