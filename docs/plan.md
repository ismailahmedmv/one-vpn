# Plan summary

One VPN is an open-source, free, zero-server-cost privacy VPN for iPhone, iPad, and Android designed for fast encrypted networking and reliable connectivity across restricted networks while staying sleek and Apple-native. It synthesizes proven architectural ideas from leading open-source and industry clients including **`guardianproject/orbot-apple`**, **`Diniboy1123/usque`**, **Cloudflare 1.1.1.1 / WARP**, **Psiphon**, **LetsVPN**, and **Mullvad VPN**.

## Modes

- **Full Speed** (regular default): Maximum throughput and low latency via Cloudflare MASQUE / WARP and WireGuard direct encrypted routing.
- **Full Mask** (enhanced privacy & obfuscation): Obfuscated transport failover via Tor bridges (`WebTunnel` HTTPS camouflage and `Snowflake` WebRTC), optional `VLESS + Reality` / `XHTTP CDN` / `Hysteria 2` custom profiles, TLS fragmentation, automatic **Traffic Padding** (~20–100%+ extra data to obscure packet size/timing patterns), optional **Multi-Hop Routing** (under `Settings → Advanced Options`, enabled only in Full Mask), and optional regional direct routing (64 regional domain suffixes).

## Roadmap

### v1 (100% Zero-Server-Cost Free MVP)
- **Zero servers to rent or maintain ($0/month)**:
  1. **Cloudflare `1.1.1.1` / `1.1.1.2` / `1.1.1.3` & WARP (`MASQUE`)** — encrypted DNS anywhere and fast free tunneling on open networks.
  2. **Built-in Tor via `Arti` / `IPtProxy` (`MIT / Apache-2.0`, non-GPL)** with **`WebTunnel` (HTTPS)** and **`Snowflake` (WebRTC)** volunteer bridges — $0/month, community-maintained, resilient in filtered networks.
  3. **Optional BYO Custom Config Import** (`vless://`, `hysteria2://` / `hy2://`, WireGuard INI) — powered by `Xray-core` (`MPL-2.0`), `Hysteria 2` (`MIT`), and `wireguard-go` (`MIT`).
  - Optional free control plane: GitHub Pages or Cloudflare Workers free tier (`100k req/day`) for signed route/tactics updates only (never bulk proxy traffic).
- **Design Standard (Apple iOS 26 Liquid Glass HIG)**: Light (default) and Dark themes, translucent multi-layer Liquid Glass surfaces refracting soft ambient gradients, minimal *iPhone → Relay* arc stage, **4-detent horizontal magnetic Liquid Glass Master Switch** (`Off · DNS · Speed · Mask`), ActivityKit Dynamic Island Live Activity (`OneVPNWidgets`), floating capsule tab bar, native `insetGrouped` lists, Apple switches, and crisp SF Symbols inside two-stop gradient squircles.
- **Cloudflare 1.1.1.1 for Families DNS Filtering**: `1.1.1.1` Standard, `1.1.1.2` Malware, `1.1.1.3` Family, plus `Quad9`, `AdGuard DNS`, and `System Default`.
- **Optional Ad & Tracker Blocking (from One Browser)**: Two opt-in DNS-level toggles (default **off**) backed by compact lists adapted from One Browser (`ad-domains.txt` and `tracker-domains.txt`, 150 domains total). Browser-layer shields (HTTPS upgrades, pop-up blocking, and `utm_`/`fbclid` query-parameter stripping) run in One Browser and the planned browser extension.
- **Smart Split Tunneling**: `Exclude` vs `Include Only`, `Regional Direct` (64 domain suffixes), `Local Network (LAN)`, `Pause on Trusted Wi-Fi`, searchable **Applications** selector (curated Domain/CIDR Rule-Packs on consumer iPhone + native `NEAppRule` on MDM devices; OS-level per-app `VpnService.Builder` on Android), and custom domain/IP/CIDR rules.
- **Privacy Hardening**: Anonymous 16-digit random ID (no email/phone/logs), Kill Switch, Post-Quantum hybrid key preference (`X25519 + ML-KEM-768`), **Traffic Padding** (optional in Full Speed, **always on automatically in Full Mask**, ~20–100%+ extra data overhead), **Multi-Hop** (hidden under `Advanced Options`, enabled only in Full Mask), and Face ID lock.
- **Custom Profile Import (BYO)**: `.ovpn` (OpenVPN), WireGuard `.conf`/INI, `vless://`, and `hysteria2://` / `hy2://` import via file picker or paste sheet (QR scanner hook planned).

### v2
- Integrate prebuilt non-GPL frameworks (`usque` MASQUE `.xcframework`, `Leaf` Rust router, `IPtProxy`/`Arti` Tor transports, `Xray-core` optional BYO engine) into `PacketTunnelProvider.swift`.
- Native Kotlin / Jetpack Compose Android client with `VpnService` per-app split tunneling and Quick Settings tile.
- Full Maybenot (`MIT/Apache-2.0`) traffic-analysis defense state machine and latency-ranked node selection.
- Optional EasyList / EasyPrivacy domain-only list updater (with CC BY-SA attribution) and signed remote route/tactics updater hosted on GitHub Pages.

### v3 (Universal OS Coverage)
- **macOS** native SwiftUI + `NEPacketTunnelProvider` sharing 85%+ of `ios/OneVPN/Shared/` code (`macos-15` free runner).
- **Windows & Linux** desktop clients pairing the shared Go/Rust non-GPL core (`usque`, `Leaf`, `IPtProxy`/`Arti`, `Xray-core`) with a lightweight desktop shell (e.g., Tauri/WinUI/GTK or Compose Multiplatform), built on free standard `windows-latest` and `ubuntu-latest` runners.
- **Browser Extensions (Chrome, Edge, Brave, Firefox — Manifest V3)**: Lightweight `chrome.proxy` / `browser.proxy` extension plus One Browser's link-tracker stripping (`utm_*`, `fbclid`) and HTTPS upgrade helpers. Note: browser extensions alone cannot create a system-wide VPN/TUN interface; they route browser traffic through the local One VPN desktop companion proxy or an HTTPS/MASQUE endpoint.

## Platform Coverage Matrix

| Platform | Status | Tunnel / Networking Layer | Build Runner (Free Standard) |
| --- | --- | --- | --- |
| **iOS (iPhone)** | Implemented (UI/Store/Tests) | `NEPacketTunnelProvider` + `OneVPNWidgets` | `macos-15` |
| **iPadOS (iPad)** | Targeted (`TARGETED_DEVICE_FAMILY: "1,2"`) | `NEPacketTunnelProvider` + `OneVPNWidgets` | `macos-15` |
| **Android** | Scaffolded (Gradle wrapper + synced assets) | `VpnService` (native per-app split tunneling) | `ubuntu-latest` |
| **macOS** | Planned (v3) | Shared SwiftUI + `NEPacketTunnelProvider` | `macos-15` |
| **Windows** | Planned (v3) | Shared Go/Rust core + Wintun | `windows-latest` |
| **Linux** | Planned (v3) | Shared Go/Rust core + `/dev/net/tun` | `ubuntu-latest` |
| **Chrome / Edge / Brave / Firefox** | Planned (v3, MV3 Extension) | `proxy` API (browser traffic only; companion or remote proxy) | `ubuntu-latest` |

## Open-Source Reference Architecture Lessons

- **`Diniboy1123/usque` (`MIT`)**: Clean-room Go implementation of Cloudflare WARP's **MASQUE (`CONNECT-IP` RFC 9484 over HTTP/3 + QUIC)**. Compiles to iOS `.xcframework` and Android `.aar` via `gomobile bind` on GitHub Actions (`macos-15` / `ubuntu-latest`) for **Full Speed** mode without proprietary binaries.
- **`guardianproject/orbot-apple` (`MIT` / `Apache-2.0`)**: Combines **`Leaf` (`Apache-2.0`)** (low-memory Rust TUN/proxy router) with **`IPtProxy` (`MIT`)** (Go pluggable transports for `Snowflake` and `WebTunnel`). **Critical iOS memory lesson**: Apple enforces a strict **50 MB `NEPacketTunnelProvider` Jetsam ceiling** — never load multiple Go runtimes concurrently inside the extension; instantiate only one active transport per session, use compact domain lists (~1 KB) rather than multi-megabyte GeoIP/GeoSite blobs, and aggressively tune `GOMEMLIMIT`/`GOGC` on iOS.

## Non-GPL License Audit

| Component | License | Decision | Notes |
| --- | --- | --- | --- |
| usque (MASQUE HTTP/3) | `MIT` | **Approved** | Cloudflare WARP `CONNECT-IP` RFC 9484 engine for **Full Speed** mode. |
| Leaf | `Apache-2.0` | **Approved** | Lightweight Rust TUN/proxy routing engine for iOS memory safety. |
| IPtProxy | `MIT` | **Approved** | Tor pluggable transports (`Snowflake` / `WebTunnel`) for **Full Mask** mode. |
| Arti (Tor Rust client) | `MIT / Apache-2.0` | **Approved** | Memory-safe Tor client candidate for iOS/Android. |
| Xray-core | `MPL-2.0` | **Approved** | Optional BYO tunnel engine (`VLESS + Reality`, `XHTTP/WS`). |
| Hysteria 2 | `MIT` | **Approved** | Optional obfuscated QUIC transport (`Salamander`). |
| wireguard-go | `MIT` | **Approved** | Optional standard UDP WireGuard transport. |
| Maybenot | `MIT / Apache-2.0` | **Candidate (v2)** | Traffic-analysis defense framework (DAITA concept). |
| sing-box | `GPL-3.0` | **Excluded** | Violates non-GPL App Store distribution rule. |
| psiphon-tunnel-core | `GPL-3.0` | **Excluded** | Ideas only; zero code copied or linked. |
| mullvadvpn-app | `GPL-3.0` | **Excluded** | Ideas only; zero code copied or linked. |

## Performance & Reliability Targets
- Initial connect: under `2.0 s` in **Full Speed**; under `4.0 s` per failover hop in **Full Mask**.
- iOS `NEPacketTunnelProvider` memory: target under `15–20 MB` RSS (stay well below Apple's `50 MB` Jetsam ceiling).
- Leaks: zero DNS or IPv6 leaks when Full Tunnel + Kill Switch are enabled.

## App Store & Distribution Notes
- **App Store Review Guideline 5.4**: Legitimate VPN and privacy apps are allowed when built with `NEPacketTunnelProvider`, non-GPL dependencies, clear privacy/no-log disclosures, and working functionality during review.
- **Regional Storefront Availability**: Configure storefront availability in App Store Connect to comply with applicable local regulations in each region.
- **GitHub Actions CI**: Uses **standard** GitHub-hosted runners (`macos-15`, `ubuntu-latest`), which are free with unlimited minutes on public repositories. Larger/premium runners are never free and are not used. Signed releases store certificates and API keys in GitHub Encrypted Secrets.
