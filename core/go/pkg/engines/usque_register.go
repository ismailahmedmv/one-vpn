package engines

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

func usqueConfigPath(cfg config.TunnelConfig) string {
	return filepath.Join(cfg.EngineDir, "usque-config.json")
}

// Prepare registers this device with Cloudflare the first time usque is used.
// Registering accepts Cloudflare's terms, so it needs the user's own acceptance.
func (a *ProcessAdapter) Prepare(ctx context.Context, cfg config.TunnelConfig) error {
	if a.spec.Name != "usque" {
		return nil
	}
	if !cfg.CloudflareTermsAccepted {
		return failover.ErrCloudflareTermsRequired
	}
	if cfg.EngineDir == "" {
		return errors.New("usque needs a folder to keep its registration (see --state-dir)")
	}
	path := usqueConfigPath(cfg)
	if usqueRegistered(path) {
		return nil
	}

	if err := os.MkdirAll(cfg.EngineDir, 0o700); err != nil {
		return err
	}
	// usque asks before it overwrites, so give it an empty folder. MkdirTemp also
	// keeps the new private key readable by its owner only.
	tmpDir, err := os.MkdirTemp(cfg.EngineDir, "register-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmpDir)
	tmp := filepath.Join(tmpDir, "config.json")

	var output bytes.Buffer
	cmd := exec.CommandContext(ctx, a.binaryPath, "register", "--accept-tos", "-n", "One VPN Desktop", "-c", tmp)
	cmd.Stderr = &output
	if err := cmd.Run(); err != nil {
		if ctx.Err() != nil {
			return errors.New("registering with Cloudflare took too long")
		}
		return fmt.Errorf("could not register with Cloudflare: %s", lastLine(output.String(), err))
	}
	if !usqueRegistered(tmp) {
		return errors.New("could not register with Cloudflare: usque saved no registration")
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// usqueRegistered reports whether path holds a complete registration.
func usqueRegistered(path string) bool {
	data, err := os.ReadFile(path)
	if err != nil {
		return false
	}
	var saved struct {
		PrivateKey     string `json:"private_key"`
		EndpointPubKey string `json:"endpoint_pub_key"`
		IPv4           string `json:"ipv4"`
	}
	return json.Unmarshal(data, &saved) == nil &&
		saved.PrivateKey != "" && saved.EndpointPubKey != "" && saved.IPv4 != ""
}

func lastLine(output string, fallback error) string {
	lines := strings.Split(strings.TrimSpace(output), "\n")
	line := strings.TrimSpace(lines[len(lines)-1])
	if line == "" {
		return fallback.Error()
	}
	if len(line) > 200 {
		line = line[:200]
	}
	return line
}
