# One VPN

An open-source, free, zero-server-cost privacy VPN built with native Apple iOS 26 Liquid Glass aesthetics and adaptive routing for restricted networks. Currently implemented for **iPhone & iPad**, scaffolded for **Android**, and architected for **macOS, Windows, Linux, and MV3 browser extensions (Chrome/Edge/Brave/Firefox)**.

- **Full Speed** (default): Direct, low-latency encrypted routing via Cloudflare MASQUE / WARP and WireGuard.
- **Full Mask**: Obfuscated transport routing via Tor bridges (`WebTunnel` HTTPS camouflage and `Snowflake` WebRTC), optional `VLESS + Reality` / `Hysteria 2` custom profiles, TLS fragmentation, **automatic Traffic Padding**, optional **Multi-Hop** (under `Advanced Options`), and regional direct routing.
- **Optional Ad & Tracker Blocking**: Opt-in DNS-level filters (off by default) adapted from **One Browser** (`ad-domains.txt` and `tracker-domains.txt`, 150 domains total).

Licensed under the [MIT License](LICENSE). All shipping dependencies follow a strict **non-GPL** policy.

## Build & Test

- **iOS & iPadOS** (Xcode 15+ / iOS 17+; Xcode 26+ enables Liquid Glass):
  ```bash
  cd ios
  xcodegen generate
  open OneVPN.xcodeproj
  ```
  Configure your Apple `DEVELOPMENT_TEAM` locally inside Xcode or in a gitignored `ios/LocalSigning.xcconfig` file for Release/TestFlight signing. Debug Simulator builds and unit tests run with no signing profile required.
- **Android** (planned client; Gradle wrapper & shared assets ready):
  Open `android/` in Android Studio once Android source files are added.
- **GitHub Actions**: `.github/workflows/ios.yml` (`macos-15`, standard runner), `.github/workflows/testflight.yml` (`macos-15`, manual release), and `.github/workflows/android.yml` (`ubuntu-latest`, standard runner) all use **standard GitHub-hosted runners**, which are free with unlimited minutes on public repositories.

## Shared Routing Lists & Zero-Server Catalog

`tools/build_routing_lists.py` validates and syncs the shared files into both `ios/OneVPN/Resources/` and `android/app/src/main/assets/`:

- `tools/routing/regional-direct-domains.txt` — 64 regional domain suffixes routed directly when **Full Mask** regional split routing is enabled.
- `tools/routing/ad-domains.txt` — 78 ad & pop-under domains (optional DNS blocklist adapted from One Browser).
- `tools/routing/tracker-domains.txt` — 72 analytics, social-pixel & data-broker domains (optional DNS blocklist adapted from One Browser).
- `tools/routing/free-bootstrap-catalog.json` — zero-server free routes (`Automatic`, `Cloudflare + Tor Hybrid`, `Cloudflare WARP`, `Tor Bridge · WebTunnel`, `Tor Bridge · Snowflake`) and failover tactics.

```bash
python3 tools/build_routing_lists.py
```

## Layout

- `ios/` — Native Swift / SwiftUI app (`OneVPN`, Light & Dark Liquid Glass themes, 4-detent `Off / DNS / Speed / Mask` master switch), `NEPacketTunnelProvider` extension (`OneVPNTunnel`), Dynamic Island Live Activity (`OneVPNWidgets`), unit tests (`OneVPNTests`), and UI tests (`OneVPNUITests`).
- `android/` — Gradle wrapper and synced assets for the upcoming Kotlin / Jetpack Compose client (`VpnService`).
- `docs/plan.md` — Full roadmap, **Universal OS Coverage Matrix** (iOS/iPadOS, Android, macOS, Windows, Linux, Chrome/MV3 extensions), license audit, and open-source learnings.
- `core/` — Non-GPL tunnel core JSON contract (`schemas/tunnel-config.schema.json`) and open-source engine architecture notes.
- `tools/` — Shared routing validator and generator.
- `docs/` — Roadmap (`plan.md`), license audit, open-source reference learnings (`orbot-apple`, `usque`), visual switch mockups (`mockups/`), and interactive prototype (`mockup.html`).

## Project Principles

- **Zero-server default**: No paid VPS or account required; optional BYO import supports `vless://`, `hysteria2://`, and WireGuard INI.
- **Strict non-GPL**: `Arti` (`MIT/Apache-2.0`), `Leaf` (`Apache-2.0`), `IPtProxy` (`MIT`), `usque` (`MIT`), `Xray-core` (`MPL-2.0`), `Hysteria 2` (`MIT`), and `wireguard-go` (`MIT`). GPL-3.0 projects are studied for architectural ideas only.
- **Privacy first**: No email, phone number, or browsing logs.
- **Secret hygiene**: Signing certificates, provisioning profiles, and API keys stay outside Git (use GitHub Encrypted Secrets for CI releases).
