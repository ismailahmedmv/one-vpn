package engines

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
)

// EngineSpec describes an external non-GPL tunnel binary supported by ProcessAdapter.
type EngineSpec struct {
	Name       string
	BinaryName string
	License    string
	Protocols  []config.Protocol
}

// ProcessAdapter runs an approved non-GPL external tunnel binary (such as usque,
// arti, xray, or hysteria) bound strictly to a loopback SOCKS5 port and tunnels
// traffic through DialSOCKS5.
type ProcessAdapter struct {
	spec       EngineSpec
	binaryPath string

	mu         sync.Mutex
	cmd        *exec.Cmd
	exited     chan struct{} // closed when cmd exits
	socksAddr  string
	tempConfig string
	running    bool
}

// NewProcessAdapter constructs a ProcessAdapter for spec at binaryPath.
func NewProcessAdapter(spec EngineSpec, binaryPath string) (*ProcessAdapter, error) {
	if err := failover.ValidateNonGPLLicense(spec.License); err != nil {
		return nil, err
	}
	if strings.TrimSpace(binaryPath) == "" {
		return nil, fmt.Errorf("engine %s binary path must not be empty", spec.Name)
	}
	return &ProcessAdapter{
		spec:       spec,
		binaryPath: binaryPath,
	}, nil
}

func (a *ProcessAdapter) Info() failover.AdapterInfo {
	_, err := os.Stat(a.binaryPath)
	return failover.AdapterInfo{
		Name:      a.spec.Name,
		License:   a.spec.License,
		Protocols: append([]config.Protocol(nil), a.spec.Protocols...),
		Available: err == nil,
	}
}

func (a *ProcessAdapter) Supports(proto config.Protocol) bool {
	for _, p := range a.spec.Protocols {
		if p == proto {
			return true
		}
	}
	return false
}

func (a *ProcessAdapter) Start(ctx context.Context, cfg config.TunnelConfig, proto config.Protocol) (*failover.Session, error) {
	if !a.Supports(proto) {
		return nil, fmt.Errorf("%w: %s does not support %s", failover.ErrNoAdapterForProtocol, a.spec.Name, proto)
	}
	if _, err := os.Stat(a.binaryPath); err != nil {
		return nil, fmt.Errorf("engine %s binary unavailable at %s: %w", a.spec.Name, a.binaryPath, err)
	}

	// Ensure any previous subprocess owned by this adapter is stopped.
	_ = a.Stop(ctx)

	port, err := reserveEphemeralLoopbackPort()
	if err != nil {
		return nil, fmt.Errorf("reserve loopback port for %s: %w", a.spec.Name, err)
	}
	socksAddr := net.JoinHostPort("127.0.0.1", strconv.Itoa(port))

	args, tempFile, err := buildEngineArgs(a.spec.Name, port, cfg, proto)
	if err != nil {
		return nil, err
	}

	cmd := exec.Command(a.binaryPath, args...)
	cmd.Stdin = nil
	cmd.Stdout = nil
	cmd.Stderr = nil

	if err := cmd.Start(); err != nil {
		if tempFile != "" {
			_ = os.Remove(tempFile)
		}
		return nil, fmt.Errorf("start engine %s: %w", a.spec.Name, err)
	}

	exited := make(chan struct{})
	go func() {
		_ = cmd.Wait()
		close(exited)
	}()

	if err := waitForLoopbackTCP(ctx, socksAddr); err != nil {
		_ = cmd.Process.Kill()
		<-exited
		if tempFile != "" {
			_ = os.Remove(tempFile)
		}
		return nil, fmt.Errorf("engine %s did not open %s: %w", a.spec.Name, socksAddr, err)
	}

	a.mu.Lock()
	a.cmd = cmd
	a.exited = exited
	a.socksAddr = socksAddr
	a.tempConfig = tempFile
	a.running = true
	a.mu.Unlock()

	return &failover.Session{
		Protocol:       proto,
		AdapterName:    a.spec.Name,
		AdapterLicense: a.spec.License,
		Simulated:      false,
		StartedAt:      time.Now().UTC(),
		TrafficPadding: cfg.EffectiveTrafficPadding(),
		MultiHop:       cfg.EffectiveMultiHop(),
	}, nil
}

func (a *ProcessAdapter) Stop(_ context.Context) error {
	a.mu.Lock()
	cmd := a.cmd
	exited := a.exited
	tempFile := a.tempConfig
	a.cmd = nil
	a.exited = nil
	a.tempConfig = ""
	a.socksAddr = ""
	a.running = false
	a.mu.Unlock()

	var firstErr error
	if cmd != nil && cmd.Process != nil {
		firstErr = killAndWait(cmd.Process, exited)
	}
	if tempFile != "" {
		_ = os.Remove(tempFile)
	}
	return firstErr
}

// killAndWait ends the engine. An engine that already exited is not an error:
// Windows reports "invalid argument" for it rather than os.ErrProcessDone.
func killAndWait(proc *os.Process, exited <-chan struct{}) error {
	select {
	case <-exited:
		return nil
	default:
	}
	killErr := proc.Kill()
	select {
	case <-exited:
		return nil
	case <-time.After(5 * time.Second):
		if killErr == nil {
			killErr = errors.New("engine did not exit after being killed")
		}
		return killErr
	}
}

// Alive reports whether the engine process is still running.
func (a *ProcessAdapter) Alive() bool {
	a.mu.Lock()
	running, exited := a.running, a.exited
	a.mu.Unlock()
	if !running {
		return false
	}
	select {
	case <-exited:
		return false
	default:
		return true
	}
}

func (a *ProcessAdapter) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	if !strings.HasPrefix(network, "tcp") {
		return nil, fmt.Errorf("engine %s supports tcp tunneling via SOCKS5, got %s", a.spec.Name, network)
	}
	a.mu.Lock()
	addr := a.socksAddr
	a.mu.Unlock()
	// Another program can take a dead engine's port, so never dial it.
	if !a.Alive() || addr == "" {
		return nil, fmt.Errorf("engine %s is not running", a.spec.Name)
	}
	return DialSOCKS5(ctx, addr, address)
}

func reserveEphemeralLoopbackPort() (int, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	tcpAddr, ok := ln.Addr().(*net.TCPAddr)
	port := 0
	if ok {
		port = tcpAddr.Port
	}
	_ = ln.Close()
	if port <= 0 {
		return 0, errors.New("could not determine ephemeral loopback port")
	}
	return port, nil
}

func waitForLoopbackTCP(ctx context.Context, addr string) error {
	deadline := time.Now().Add(4 * time.Second)
	if ctxDeadline, ok := ctx.Deadline(); ok && ctxDeadline.Before(deadline) {
		deadline = ctxDeadline
	}
	dialer := &net.Dialer{Timeout: 200 * time.Millisecond}
	for time.Now().Before(deadline) {
		if err := ctx.Err(); err != nil {
			return err
		}
		conn, err := dialer.DialContext(ctx, "tcp", addr)
		if err == nil {
			_ = conn.Close()
			return nil
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(75 * time.Millisecond):
		}
	}
	return fmt.Errorf("timed out waiting for %s", addr)
}

func buildEngineArgs(engineName string, port int, cfg config.TunnelConfig, proto config.Protocol) ([]string, string, error) {
	portStr := strconv.Itoa(port)
	switch engineName {
	case "usque":
		return []string{"socks", "-c", usqueConfigPath(cfg), "-b", "127.0.0.1", "-p", portStr}, "", nil
	case "onevpn-tor":
		args := []string{"--port", portStr}
		if cc := strings.TrimSpace(strings.ToUpper(cfg.ExitCountry)); len(cc) == 2 {
			args = append(args, "--country", cc)
		}
		return args, "", nil
	case "arti":
		return []string{"proxy", "-p", portStr}, "", nil
	case "xray-core":
		if cfg.Outbound == nil || strings.TrimSpace(cfg.Outbound.Host) == "" {
			return nil, "", errors.New("xray-core adapter requires an outbound configuration")
		}
		tempFile, err := writePrivateTempJSON(buildXrayConfigJSON(port, cfg.Outbound, proto))
		if err != nil {
			return nil, "", err
		}
		return []string{"run", "-c", tempFile}, tempFile, nil
	case "hysteria2":
		if cfg.Outbound == nil || strings.TrimSpace(cfg.Outbound.Host) == "" {
			return nil, "", errors.New("hysteria2 adapter requires an outbound configuration")
		}
		tempFile, err := writePrivateTempJSON(buildHysteriaConfigJSON(port, cfg.Outbound))
		if err != nil {
			return nil, "", err
		}
		return []string{"client", "-c", tempFile}, tempFile, nil
	default:
		return nil, "", fmt.Errorf("unsupported external engine %q", engineName)
	}
}

func writePrivateTempJSON(payload map[string]any) (string, error) {
	data, err := json.Marshal(payload)
	if err != nil {
		return "", fmt.Errorf("marshal engine config: %w", err)
	}
	f, err := os.CreateTemp("", "onevpn-engine-*.json")
	if err != nil {
		return "", fmt.Errorf("create temp engine config: %w", err)
	}
	name := f.Name()
	if err := f.Chmod(0o600); err != nil {
		_ = f.Close()
		_ = os.Remove(name)
		return "", fmt.Errorf("chmod temp engine config: %w", err)
	}
	if _, err := f.Write(data); err != nil {
		_ = f.Close()
		_ = os.Remove(name)
		return "", fmt.Errorf("write temp engine config: %w", err)
	}
	if err := f.Close(); err != nil {
		_ = os.Remove(name)
		return "", fmt.Errorf("close temp engine config: %w", err)
	}
	return name, nil
}

func buildXrayConfigJSON(port int, out *config.OutboundConfig, proto config.Protocol) map[string]any {
	outboundPort := out.Port
	if outboundPort <= 0 {
		outboundPort = 443
	}
	network := out.Transport
	if network == "" {
		if proto == config.ProtocolVLESSXHTTPCDN {
			network = "xhttp"
		} else {
			network = "tcp"
		}
	}
	streamSettings := map[string]any{
		"network": network,
	}
	if proto == config.ProtocolVLESSReality {
		streamSettings["security"] = "reality"
		streamSettings["realitySettings"] = map[string]any{
			"serverName":  out.SNI,
			"publicKey":   out.PublicKey,
			"shortId":     out.ShortID,
			"fingerprint": out.Fingerprint,
		}
	} else {
		streamSettings["security"] = "tls"
		streamSettings["tlsSettings"] = map[string]any{
			"serverName": out.SNI,
		}
		if out.Path != "" {
			streamSettings["xhttpSettings"] = map[string]any{"path": out.Path}
		}
	}
	return map[string]any{
		"log": map[string]any{"loglevel": "none"},
		"inbounds": []map[string]any{
			{
				"listen":   "127.0.0.1",
				"port":     port,
				"protocol": "socks",
				"settings": map[string]any{"udp": false},
			},
		},
		"outbounds": []map[string]any{
			{
				"protocol": "vless",
				"settings": map[string]any{
					"vnext": []map[string]any{
						{
							"address": out.Host,
							"port":    outboundPort,
							"users": []map[string]any{
								{
									"id":         out.UUID,
									"encryption": "none",
								},
							},
						},
					},
				},
				"streamSettings": streamSettings,
			},
		},
	}
}

func buildHysteriaConfigJSON(port int, out *config.OutboundConfig) map[string]any {
	outboundPort := out.Port
	if outboundPort <= 0 {
		outboundPort = 443
	}
	cfg := map[string]any{
		"server": net.JoinHostPort(out.Host, strconv.Itoa(outboundPort)),
		"auth":   out.UUID,
		"socks5": map[string]any{
			"listen": net.JoinHostPort("127.0.0.1", strconv.Itoa(port)),
		},
	}
	if out.SNI != "" {
		cfg["tls"] = map[string]any{"sni": out.SNI}
	}
	if out.Obfs != "" {
		cfg["obfs"] = map[string]any{
			"type": out.Obfs,
			"salamander": map[string]any{
				"password": out.ObfsPassword,
			},
		}
	}
	return cfg
}
