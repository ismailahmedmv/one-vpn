package engines

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

// KnownSpecs returns the approved non-GPL external desktop engine binaries in
// discovery priority order.
func KnownSpecs() []EngineSpec {
	return []EngineSpec{
		{
			Name:       "usque",
			BinaryName: "usque",
			License:    "MIT",
			Protocols:  []config.Protocol{config.ProtocolMASQUE},
		},
		{
			Name:       "onevpn-tor",
			BinaryName: "onevpn-tor",
			License:    "MIT/Apache-2.0",
			Protocols:  []config.Protocol{config.ProtocolTorWebTunnel, config.ProtocolTorSnowflake},
		},
		{
			Name:       "arti",
			BinaryName: "arti",
			License:    "MIT/Apache-2.0",
			Protocols:  []config.Protocol{config.ProtocolTorWebTunnel, config.ProtocolTorSnowflake},
		},
		{
			Name:       "xray-core",
			BinaryName: "xray",
			License:    "MPL-2.0",
			Protocols:  []config.Protocol{config.ProtocolVLESSReality, config.ProtocolVLESSXHTTPCDN},
		},
		{
			Name:       "hysteria2",
			BinaryName: "hysteria",
			License:    "MIT",
			Protocols:  []config.Protocol{config.ProtocolHysteria2},
		},
	}
}

// BuildDefaultRegistry probes engineDir, <executable-dir>/engines, and PATH for
// approved non-GPL engine binaries, registering every discovered adapter ahead
// of the zero-dependency DirectFallbackAdapter.
func BuildDefaultRegistry(engineDir string) (*failover.Registry, []failover.AdapterInfo) {
	reg := failover.NewRegistry()
	searchDirs := buildSearchDirs(engineDir)

	for _, spec := range KnownSpecs() {
		binaryPath := locateBinary(spec.BinaryName, searchDirs)
		if binaryPath == "" {
			continue
		}
		adapter, err := NewProcessAdapter(spec, binaryPath)
		if err != nil {
			continue
		}
		_ = reg.Register(adapter)
	}

	_ = reg.Register(failover.NewDirectFallbackAdapter())
	return reg, reg.List()
}

func buildSearchDirs(engineDir string) []string {
	var dirs []string
	if engineDir != "" {
		dirs = append(dirs, engineDir)
	}
	if exe, err := os.Executable(); err == nil {
		dirs = append(dirs, filepath.Join(filepath.Dir(exe), "engines"))
	}
	return dirs
}

func locateBinary(baseName string, searchDirs []string) string {
	candidates := []string{baseName}
	if runtime.GOOS == "windows" {
		candidates = []string{baseName + ".exe", baseName}
	}
	for _, dir := range searchDirs {
		for _, name := range candidates {
			full := filepath.Join(dir, name)
			info, err := os.Stat(full)
			if err == nil && !info.IsDir() {
				return full
			}
		}
	}
	for _, name := range candidates {
		if found, err := exec.LookPath(name); err == nil {
			return found
		}
	}
	return ""
}
