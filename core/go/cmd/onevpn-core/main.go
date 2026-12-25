package main

import (
	"context"
	"flag"
	"fmt"
	"net/netip"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"runtime"
	"strings"
	"time"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/daemon"
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/engines"
)

func main() {
	var (
		showUI      = flag.Bool("ui", false, "Serve the Liquid Glass desktop console on --control-addr and open it in the browser")
		noOpen      = flag.Bool("no-open", false, "Do not auto-open the browser when --ui is enabled")
		uiDir       = flag.String("ui-dir", "", "Optional directory containing a custom desktop index.html (falls back to embedded UI)")
		enginesDir  = flag.String("engines-dir", "", "Optional directory containing non-GPL engine binaries (usque, arti, xray, hysteria)")
		modeFlag    = flag.String("mode", string(config.ModeOff), "Initial VPN mode: off, dns, speed, or mask")
		proxyAddr   = flag.String("proxy-addr", daemon.DefaultProxyAddr, "Loopback HTTP CONNECT and SOCKS5 proxy listen address")
		controlAddr = flag.String("control-addr", daemon.DefaultControlAddr, "Loopback control HTTP API listen address")
		showVersion = flag.Bool("version", false, "Print version information and exit")
	)
	flag.Parse()

	if *showVersion {
		fmt.Printf("onevpn-core %s (%s/%s)\n", daemon.Version, runtime.GOOS, runtime.GOARCH)
		return
	}

	initialMode, err := config.ParseMasterMode(*modeFlag)
	if err != nil {
		fmt.Fprintf(os.Stderr, "onevpn-core: %v\n", err)
		os.Exit(2)
	}

	registry, discovered := engines.BuildDefaultRegistry(*enginesDir)

	d, err := daemon.New(daemon.Options{
		ControlAddr: *controlAddr,
		ProxyAddr:   *proxyAddr,
		InitialMode: initialMode,
		ServeUI:     *showUI,
		UIDir:       *uiDir,
		Registry:    registry,
	})
	if err != nil {
		fmt.Fprintf(os.Stderr, "onevpn-core: %v\n", err)
		os.Exit(1)
	}

	ctx, stop := signal.NotifyContext(context.Background(), shutdownSignals()...)
	defer stop()

	if err := d.Start(ctx); err != nil {
		fmt.Fprintf(os.Stderr, "onevpn-core: %v\n", err)
		os.Exit(1)
	}

	engineNames := make([]string, 0, len(discovered))
	for _, info := range discovered {
		engineNames = append(engineNames, fmt.Sprintf("%s (%s)", info.Name, info.License))
	}
	fmt.Printf("One VPN Core %s started\n", daemon.Version)
	fmt.Printf("  Mode:        %s\n", initialMode)
	fmt.Printf("  Engines:     %s\n", strings.Join(engineNames, ", "))
	fmt.Printf("  Proxy:       http://%s (HTTP CONNECT + SOCKS5)\n", d.ProxyAddr())
	fmt.Printf("  Control API: http://%s/api/status\n", d.ControlAddr())
	if *showUI {
		uiURL := "http://" + d.ControlAddr() + "/"
		fmt.Printf("  Desktop UI:  %s\n", uiURL)
		if !*noOpen {
			go openBrowser(uiURL)
		}
	}

	<-ctx.Done()

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := d.Shutdown(shutdownCtx); err != nil {
		fmt.Fprintf(os.Stderr, "onevpn-core: shutdown warning: %v\n", err)
	}
}

// openBrowser launches the OS default browser strictly for validated loopback UI URLs.
func openBrowser(rawURL string) {
	u, err := url.Parse(rawURL)
	if err != nil || u.Scheme != "http" || u.RawQuery != "" || u.Fragment != "" {
		return
	}
	host := strings.ToLower(strings.Trim(u.Hostname(), "[]"))
	if host != "localhost" {
		ip, err := netip.ParseAddr(host)
		if err != nil || !ip.IsLoopback() {
			return
		}
	}

	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", rawURL)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", rawURL)
	default:
		cmd = exec.Command("xdg-open", rawURL)
	}
	_ = cmd.Start()
}
