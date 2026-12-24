# One VPN — Handoff

## Current Status
- Open-source **MIT-licensed** public repository using **standard** free GitHub-hosted runners (`macos-15`, `ubuntu-latest`).
- **iOS / iPadOS app (`ios/`)**: Native Swift / SwiftUI (iOS 17+, iOS 26 Liquid Glass, `TARGETED_DEVICE_FAMILY: "1,2"`) with **Light** (default) and **Dark** themes, **4-detent horizontal magnetic Liquid Glass Master Switch** (`Off · DNS · Speed · Mask`), Dynamic Island Live Activity (`OneVPNWidgets`), `NEPacketTunnelProvider` extension (`OneVPNTunnel`), optional DNS **Ad & Tracker Blocking** (adapted from One Browser, off by default), **automatic Traffic Padding in Full Mask**, **Multi-Hop** under `Settings → Advanced Options` (Full Mask only), `.ovpn`/`.conf` import, `OneVPNTests`, and `OneVPNUITests`.
- **Android (`android/`)**: Gradle wrapper and synced shared assets (regional direct, ad/tracker lists, free catalog) ready for the upcoming Kotlin / Compose `VpnService` client.
- **Universal OS roadmap**: Documented in `docs/plan.md` covering macOS, Windows, Linux, and MV3 browser extensions (Chrome/Edge/Brave/Firefox proxy-layer caveat).
- **TestFlight workflow**: Manual release workflow ready at `.github/workflows/testflight.yml` using GitHub Encrypted Secrets.

## Key Design Decisions
- **100% Zero-Server-Cost Default**: Cloudflare `1.1.1.1` / `1.1.1.2` / `1.1.1.3` & WARP (`MASQUE`), Tor `WebTunnel` / `Snowflake` volunteer bridges, and optional BYO config import (`vless://`, `hysteria2://`, WireGuard INI).
- **Non-GPL Stack**: `usque` (`MIT`), `Leaf` (`Apache-2.0`), `IPtProxy` (`MIT`), `Arti` (`MIT/Apache-2.0`), `Xray-core` (`MPL-2.0`), `Hysteria 2` (`MIT`), `wireguard-go` (`MIT`). No GPL-3.0 code copied or linked.
- **iOS 50 MB Extension Memory Budget**: Learned from `orbot-apple` — run only one active transport per session, keep domain lists compact, and tune Go memory limits aggressively inside `NEPacketTunnelProvider`.
- **Split Tunneling**: Exclude/Include modes, 64-domain regional direct routing, LAN bypass, Trusted Wi-Fi pause, searchable App Rule-Packs (native `NEAppRule` on MDM iOS; OS-level per-app `VpnService` on Android), and custom domains/CIDRs.
- **Signing Hygiene**: Keep `DEVELOPMENT_TEAM` in Xcode or a gitignored `ios/LocalSigning.xcconfig`, and keep CI certificates/keys in GitHub Encrypted Secrets.

## Next Steps
1. Verify green `iOS build` (`OneVPNTests`) on GitHub Actions `macos-15`.
2. Configure App Store Connect (`app.onevpn`, `app.onevpn.tunnel`, `group.app.onevpn`) and run `.github/workflows/testflight.yml` (with Encrypted Secrets) to upload the first TestFlight build.
3. Wire prebuilt non-GPL tunnel frameworks (`usque` MASQUE `.xcframework`, `Leaf`, `IPtProxy`/`Arti`) into `ios/OneVPNTunnel/PacketTunnelProvider.swift`.
4. Add final 1024px Light/Dark/Tinted `AppIcon` assets and scaffold the native Kotlin / Compose Android client in `android/`.
