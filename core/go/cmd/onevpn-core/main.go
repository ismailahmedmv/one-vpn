package main

import (
	"context"
	"errors"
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
	"github.com/ismailahmedmv/one-vpn/core/go/pkg/failover"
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
		stateDir    = flag.String("state-dir", "", "Folder for saved settings and profiles (default: onevpn in the user's configuration folder)")
		acceptTerms = flag.Bool("accept-cloudflare-terms", false, "You have read and accept "+daemon.CloudflareTermsURL+" (needed once for Cloudflare routes; the desktop console asks too)")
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

	if *stateDir == "" {
		if *stateDir, err = daemon.DefaultStateDir(); err != nil {
			fmt.Fprintf(os.Stderr, "onevpn-core: settings will not be saved: %v\n", err)
		}
	}

	registry, discovered := engines.BuildDefaultRegistry(*enginesDir)

	d, err := daemon.New(daemon.Options{
		ControlAddr: *controlAddr,
		ProxyAddr:   *proxyAddr,
		ServeUI:     *showUI,
		UIDir:       *uiDir,
		Registry:    registry,
		StateDir:    *stateDir,

		AcceptCloudflareTerms: *acceptTerms,
		// Set before the proxy listens, so nothing goes out directly while connecting.
		RequireTunnel: initialMode == config.ModeSpeed || initialMode == config.ModeMask,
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

	// A failed tunnel must not stop the companion: the proxy keeps refusing
	// traffic and the console can show why. Exiting would free the proxy port,
	// and apps that skip a dead proxy would then connect directly.
	activeMode := initialMode
	if initialMode != config.ModeOff {
		if _, err := d.SetMode(ctx, initialMode); err != nil {
			activeMode = config.ModeOff
			fmt.Fprintf(os.Stderr, "onevpn-core: could not start %s mode: %v\n", initialMode, err)
			if errors.Is(err, failover.ErrCloudflareTermsRequired) {
				fmt.Fprintf(os.Stderr, "onevpn-core: read %s, then accept in the desktop console (--ui) or start with --accept-cloudflare-terms\n", daemon.CloudflareTermsURL)
			}
			fmt.Fprintln(os.Stderr, "onevpn-core: not connected; proxy traffic is blocked until you select Off or DNS Only")
		}
	}

	engineNames := make([]string, 0, len(discovered))
	for _, info := range discovered {
		engineNames = append(engineNames, fmt.Sprintf("%s (%s)", info.Name, info.License))
	}
	if len(engineNames) == 0 {
		engineNames = append(engineNames, "none installed (Full Speed and Full Mask need one)")
	}
	if warning := d.Status().StorageWarning; warning != "" {
		fmt.Fprintf(os.Stderr, "onevpn-core: %s\n", warning)
	}
	fmt.Printf("One VPN Core %s started\n", daemon.Version)
	fmt.Printf("  Mode:        %s\n", activeMode)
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
