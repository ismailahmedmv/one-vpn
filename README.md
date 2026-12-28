# One VPN

A source-available, free, zero-server-cost privacy VPN with native **iPhone, iPad, macOS, and Android** apps, a zero-dependency non-GPL **Go core & desktop console** (**Windows, Linux, macOS**), and a **Manifest V3 browser extension** (**Chrome, Edge, Brave, Firefox**).

- **Full Speed** (default): Direct, low-latency encrypted routing via Cloudflare MASQUE / WARP and WireGuard.
- **Full Mask**: Obfuscated transport routing via Tor bridges (`WebTunnel` HTTPS camouflage and `Snowflake` WebRTC), optional `VLESS + Reality` / `Hysteria 2` custom profiles, TLS fragmentation, **automatic Traffic Padding**, optional **Multi-Hop** (under `Advanced Options`), and regional direct routing.
- **Optional Ad & Tracker Blocking**: Opt-in DNS-level filters (off by default) adapted from **One Browser** (`ad-domains.txt` and `tracker-domains.txt`, 150 domains total).

Licensed under a [Source-Available (All Rights Reserved)](LICENSE) license: public for transparency and security auditing, with copying and redistribution prohibited without permission. All shipping third-party dependencies follow a strict **non-GPL** policy.

## Build & Test

- **iOS & iPadOS** (Xcode 15+ / iOS 17+; Xcode 26+ enables Liquid Glass):
  ```bash
  cd ios
  xcodegen generate
  open OneVPN.xcodeproj
  ```
  Configure your Apple `DEVELOPMENT_TEAM` locally inside Xcode or in a gitignored `ios/LocalSigning.xcconfig` file for Release/TestFlight signing. Debug Simulator builds and unit tests run with no signing profile required.
- **macOS** (macOS 14+, SwiftUI + `MenuBarExtra` + `NEPacketTunnelProvider`): `cd macos && xcodegen generate && open OneVPNMac.xcodeproj`.
- **Android** (`minSdk 26`, `compileSdk 36`, Kotlin / Jetpack Compose + `VpnService`): `cd android && ./gradlew :app:testDebugUnitTest :app:assembleDebug`.
- **Go Core & Desktop Console** (Go 1.22, zero external deps): `cd core/go && go test -race ./... && go run ./cmd/onevpn-core --ui`.
- **Browser Extension (MV3 — Chrome, Edge, Brave, Firefox)**: Load unpacked `extensions/browser/` (validate with `python3 extensions/browser/validate_extension.py`).
- **Screen, accessibility and random tap tests**: `cd tests/web && npm ci && npm test` for the desktop UI and browser extension. The phone and Mac ones run in GitHub Actions.
- **Release**: GitHub → Actions → **Release**, or `./tools/release.sh testers` ([how it works](docs/releasing.md)).
- **GitHub Actions (free standard runners only)**: `builds.yml` runs `ios.yml` and `android.yml` first, then `macos.yml`, `desktop-core.yml`, `tor-core.yml`, `browser-ext.yml` and `web-screens.yml`. Also `guardrails.yml`, the emulator tests `android-screens.yml`, `android-update.yml` and `android-kill-switch.yml`, and the manual `release-all.yml` (`macos-15`, `ubuntu-latest`, `windows-latest`, all artifacts `retention-days: 7`).

## Shared Routing Lists & Zero-Server Catalog

`tools/build_routing_lists.py` validates and syncs the shared files across `ios/OneVPN/Resources/`, `android/app/src/main/assets/`, `core/go/pkg/routing/lists/`, and verifies DNR parity in `extensions/browser/rules/`:

- `tools/routing/regional-direct-domains.txt` — 64 regional domain suffixes routed directly when **Full Mask** regional split routing is enabled.
- `tools/routing/ad-domains.txt` — 78 ad & pop-under domains (optional DNS blocklist adapted from One Browser).
- `tools/routing/tracker-domains.txt` — 72 analytics, social-pixel & data-broker domains (optional DNS blocklist adapted from One Browser).
- `tools/routing/free-bootstrap-catalog.json` — zero-server free routes (`Automatic`, `Cloudflare + Tor Hybrid`, `Cloudflare WARP`, `Tor Bridge · WebTunnel`, `Tor Bridge · Snowflake`) and failover tactics.

```bash
python3 tools/build_routing_lists.py
```

## Layout

- `ios/` — Native Swift / SwiftUI app (`OneVPN`, Light & Dark Liquid Glass themes, 4-detent `Off / DNS / Speed / Mask` master switch), `NEPacketTunnelProvider` (`OneVPNTunnel`), Dynamic Island Live Activity (`OneVPNWidgets`), `OneVPNTests`, and `OneVPNUITests`.
- `macos/` — Native SwiftUI macOS client (`OneVPNMac` + `MenuBarExtra`), `OneVPNMacTunnel`, and `OneVPNMacTests` and `OneVPNMacUITests` sharing `ios/OneVPN/` core logic.
- `android/` — Native Kotlin / Jetpack Compose client (`app.onevpn`), dual-stack `VpnService` with OS-level per-app split tunneling, Quick Settings tile, and JVM unit tests.
- `core/` — Non-GPL zero-dependency Go 1.22 core (`core/go/`), loopback Control API + HTTP CONNECT / SOCKS5 proxy, tunnel JSON contract, and open-source engine architecture notes.
- `desktop/` — Self-contained Liquid Glass desktop console (`desktop/ui/index.html`) plus Windows (`Wintun` launcher) and Linux (`systemd` / `.desktop`) packaging templates.
- `extensions/browser/` — Manifest V3 extension for Chrome, Edge, Brave, and Firefox with 4 optional One Browser privacy shields (off by default) and `validate_extension.py`.
- `tools/` — Shared routing validator/sync (`build_routing_lists.py --check`) and repo guardrail checker (`check_guardrails.py`).
- `docs/` — Roadmap (`plan.md`), Security/Speed/Feature QA report (`qa-report.md`), icon & switch mockups (`mockups/`), and interactive prototype (`mockup.html`).

## Project Principles

- **Zero-server default**: No paid VPS or account required; optional BYO import supports `vless://`, `hysteria2://`, and WireGuard INI.
- **Strict non-GPL**: `Arti` (`MIT/Apache-2.0`), `Leaf` (`Apache-2.0`), `IPtProxy` (`MIT`), `usque` (`MIT`), `Xray-core` (`MPL-2.0`), `Hysteria 2` (`MIT`), and `wireguard-go` (`MIT`). GPL-3.0 projects are studied for architectural ideas only.
- **Privacy first**: No email, phone number, or browsing logs.
- **Secret hygiene**: Signing certificates, provisioning profiles, and API keys stay outside Git (use GitHub Encrypted Secrets for CI releases).
