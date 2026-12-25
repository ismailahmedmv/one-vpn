# One VPN — Handoff

## Current Status (Multi-OS Swarm Complete — Static QA & Guardrails Passed)
- Open-source **MIT-licensed** public repository using **standard** free GitHub-hosted runners (`macos-15`, `ubuntu-latest`, `windows-latest`, `retention-days: 7`).
- **iOS / iPadOS (`ios/`)**: Fixed Xcode 16.4 `HomeView.swift` / `Theme.swift` build errors + all 8 QA findings (per-provider DoH bootstrap IPs, IPv6 leak guard, DNS-Only Kill Switch fix, hardened OpenVPN/WireGuard/VLESS/Hy2 parser, O(labels) routing lookup, unified Multi-Hop gating). Verified `swiftc -typecheck -swift-version 5` (0 errors, 0 warnings).
- **macOS (`macos/`)**: Native SwiftUI app + `MenuBarExtra` + `OneVPNMacTunnel` + `OneVPNMacTests` sharing `ios/OneVPN/` core logic. Verified `xcodegen generate` + `swiftc -typecheck` (0 errors, 0 warnings).
- **Android (`android/`)**: Complete Kotlin / Jetpack Compose app (`app.onevpn`), dual-stack `VpnService` with OS-level per-app split tunneling, Quick Settings tile, pure JVM JUnit tests, and all 3 QA fixes applied.
- **Go Core & Desktop (`core/go/`, `desktop/`)**: Zero-dependency Go 1.22 module with loopback Control API (`127.0.0.1:10809`) + HTTP CONNECT/SOCKS5 proxy (`127.0.0.1:10808`), DNS-rebinding & self-SSRF guards, O(labels) zero-alloc routing, byte-identical embedded Desktop UI (`desktop/ui/index.html`), Windows/Linux templates, and all 4 QA fixes applied.
- **MV3 Browser Extension (`extensions/browser/`)**: Chrome/Edge/Brave/Firefox extension with 4 optional One Browser DNR shields (all off by default), Firefox Promise-only API + cold-wake probe fixes, unconditional loopback bypass, and `validate_extension.py` exiting 0.
- **Secure Secret Storage (Completed)**: Imported BYO `rawConfig` secrets are stripped from plaintext `UserDefaults` / `SharedPreferences` and stored in device-only **Apple Keychain** (`SecureProfileStore.swift`) and **AndroidKeyStore AES-256-GCM** (`SecureProfileStore.kt`), with automatic legacy plaintext migration and unit tests.
- **Pluggable Non-GPL Engine Layer (Completed)**: Added Apple `TunnelCoreAdapter.swift` (shared by iOS & macOS extensions), Go `core/go/pkg/engines/` (`DialSOCKS5`, `ProcessAdapter`, `BuildDefaultRegistry`, `--engines-dir`), and manual free-runner `.github/workflows/build-engines.yml` for MIT-licensed `usque` desktop binaries.
- **CI & Guardrails (`.github/workflows/`, `tools/`)**: 8 valid workflows (`ios.yml`, `macos.yml`, `android.yml`, `desktop-core.yml`, `browser-ext.yml`, `guardrails.yml`, `testflight.yml`, `build-engines.yml`), `tools/build_routing_lists.py --check`, and `tools/check_guardrails.py` passing cleanly. All 6 push CI workflows passed green on `52aa010`.
- **QA Report (`docs/qa-report.md`)**: 18 security, performance, and functional bugs found, fixed, and verified on disk; routing lookups benchmarked at **8.3x–12.1x** speedup on current lists (**1,559x** at 10k entries).
- **Redesigned App Icons (`docs/mockups/icons-v2/`)**: 4 flat-minimal options on deep non-white backgrounds (embedded in `docs/mockup.html`).

## Next Steps
1. Verify green GitHub Actions runs across all 6 CI workflows (`guardrails`, `ios`, `macos`, `android`, `desktop-core`, `browser-ext`) after push.
2. Pick App Icon **1–4** from `docs/mockups/icons-v2/` and export 1024px Light/Dark/Tinted PNGs into `ios/OneVPN/Assets.xcassets/AppIcon.appiconset/` and `macos/`.
3. Configure App Store Connect (`app.onevpn`, `app.onevpn.tunnel`, `app.onevpn.widgets`, `group.app.onevpn`) and run `.github/workflows/testflight.yml` with the 6 GitHub Encrypted Secrets.
4. Wire prebuilt non-GPL tunnel frameworks (`usque` MIT, `Leaf` Apache-2.0, `IPtProxy` MIT / `Arti` MIT/Apache-2.0, `Xray-core` MPL-2.0) and migrate BYO `rawConfig` storage to Keychain/Keystore in v1.1/v2.
