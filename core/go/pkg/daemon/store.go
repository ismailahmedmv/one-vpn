package daemon

import (
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/parser"
)

const (
	stateFileName    = "state.json"
	stateFileVersion = 1
	// unreadableFileName keeps a file, or profiles in it, that could not be opened.
	unreadableFileName = stateFileName + ".unreadable"

	// plainPrefix marks a config that only file permissions protect.
	plainPrefix = "plain:"
)

// savedState is the on-disk format. Released versions wrote it, so when a field
// changes, keep reading the old one and add a fixture to store_test.go.
type savedState struct {
	Version     int    `json:"version"`
	AnonymousID string `json:"anonymousId,omitempty"`
	// Settings holds only what the user changed, so defaults can still improve.
	Settings SettingsPatch  `json:"settings"`
	Profiles []savedProfile `json:"profiles,omitempty"`
	// CloudflareTerms is the version of Cloudflare's terms the user accepted.
	CloudflareTerms string `json:"cloudflareTerms,omitempty"`
}

type savedProfile struct {
	ID string `json:"id"`
	// Config is the imported text, which holds private keys. See sealSecret.
	Config string `json:"config"`
}

// DefaultStateDir returns the folder in the user's profile where the companion
// keeps settings and imported profiles.
func DefaultStateDir() (string, error) {
	base, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(base, "onevpn"), nil
}

// recordSettingsLocked remembers the fields that patch sets. Callers hold d.mu.
func (d *Daemon) recordSettingsLocked(patch SettingsPatch) {
	// These two are actions, not settings.
	patch.RegenerateAnonymousID = nil
	patch.RemoveProfileID = nil
	data, err := json.Marshal(patch)
	if err == nil {
		// Fields missing from data keep their saved value.
		err = json.Unmarshal(data, &d.savedSettings)
	}
	if err != nil {
		d.storageWarning = "Could not record a changed setting."
	}
}

// loadState restores what an earlier run saved. It never fails: the companion
// must keep running, because its proxy is what refuses unprotected traffic.
func (d *Daemon) loadState() {
	if d.opts.StateDir == "" {
		return
	}
	path := filepath.Join(d.opts.StateDir, stateFileName)
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return
	}
	if err != nil {
		// Saving now could replace good data with defaults.
		d.savingDisabled = true
		d.storageWarning = "Could not read your saved settings. Changes will not be saved."
		return
	}

	var state savedState
	if err := json.Unmarshal(data, &state); err != nil || state.Version != stateFileVersion {
		if err := os.Rename(path, filepath.Join(d.opts.StateDir, unreadableFileName)); err != nil {
			d.savingDisabled = true
			d.storageWarning = "Could not understand your saved settings. Changes will not be saved."
			return
		}
		d.storageWarning = "Could not understand your saved settings, so defaults are in use. The old file was kept as " + unreadableFileName + "."
		return
	}

	if state.AnonymousID != "" {
		d.anonymousID = state.AnonymousID
	}
	d.acceptedTerms = state.CloudflareTerms
	unreadable := map[string]bool{}
	for _, saved := range state.Profiles {
		var prof *parser.ImportedProfile
		raw, err := openSecret(saved.Config)
		if err == nil {
			prof, err = parser.Parse(raw)
		}
		if err != nil {
			unreadable[saved.ID] = true
			continue
		}
		prof.ID = saved.ID
		d.customProfiles = append(d.customProfiles, *prof)
	}
	if len(unreadable) > 0 {
		// Another version or user account may still be able to open them.
		if err := writePrivateFile(d.opts.StateDir, unreadableFileName, data); err != nil {
			d.savingDisabled = true
		}
		d.storageWarning = fmt.Sprintf("%d saved profile(s) could not be opened. Import them again. The old file was kept as %s.", len(unreadable), unreadableFileName)
	}

	if id := state.Settings.ServerID; id != nil && unreadable[*id] {
		state.Settings.ServerID = nil
	}

	// One value that this version does not know must not discard the others.
	patch := state.Settings
	if p := patch.PreferredProtocol; p != nil && !config.Protocol(strings.TrimSpace(*p)).Valid() {
		patch.PreferredProtocol = nil
	}
	if p := patch.DNSProvider; p != nil && !config.DNSProvider(strings.TrimSpace(*p)).Valid() {
		patch.DNSProvider = nil
	}
	if p := patch.SplitMode; p != nil {
		if m := config.SplitTunnelMode(strings.TrimSpace(*p)); m != config.SplitModeExclude && m != config.SplitModeInclude {
			patch.SplitMode = nil
		}
	}
	patch.RegenerateAnonymousID = nil
	patch.RemoveProfileID = nil
	if _, err := d.applySettings(patch); err != nil {
		d.storageWarning = "Some saved settings could not be restored."
	}
}

// saveState writes the current settings and profiles to disk. A failure is shown
// in the status instead of undoing the change, which already took effect.
func (d *Daemon) saveState() {
	if d.opts.StateDir == "" {
		return
	}
	// Held from snapshot to rename, so an older snapshot never lands last.
	d.saveMu.Lock()
	defer d.saveMu.Unlock()

	d.mu.RLock()
	disabled := d.savingDisabled
	profiles := append([]parser.ImportedProfile(nil), d.customProfiles...)
	settings, err := json.Marshal(d.savedSettings)
	state := savedState{Version: stateFileVersion, AnonymousID: d.anonymousID, CloudflareTerms: d.acceptedTerms}
	d.mu.RUnlock()
	if disabled {
		return
	}

	if err == nil {
		err = json.Unmarshal(settings, &state.Settings)
	}
	for _, p := range profiles {
		if err != nil {
			break
		}
		var sealed string
		sealed, err = sealSecret(p.RawConfig)
		state.Profiles = append(state.Profiles, savedProfile{ID: p.ID, Config: sealed})
	}
	var data []byte
	if err == nil {
		data, err = json.MarshalIndent(state, "", "  ")
	}
	if err == nil {
		err = writePrivateFile(d.opts.StateDir, stateFileName, data)
	}

	d.mu.Lock()
	defer d.mu.Unlock()
	if err != nil {
		d.saveFailed = true
		d.storageWarning = "Could not save your changes. They will be lost when One VPN Core restarts."
	} else if d.saveFailed {
		d.saveFailed = false
		d.storageWarning = ""
	}
}

// writePrivateFile replaces the file in one step, so a crash never leaves half of it.
func writePrivateFile(dir, name string, data []byte) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	// CreateTemp gives the file to its owner only (0600).
	tmp, err := os.CreateTemp(dir, name+".tmp-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if err == nil {
		err = tmp.Sync()
	}
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(tmp.Name(), filepath.Join(dir, name))
}
