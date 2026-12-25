# One VPN — Remote Agent Handoff

## Current Status
- **Source-Available (All Rights Reserved)** public repository (`ismailahmedmv/one-vpn`) running exclusively on **standard free GitHub-hosted runners** (`macos-26`, `ubuntu-latest`, `windows-latest`, `retention-days: 7`).
- **Store Identifiers (App Store Connect & Google Play Console):**
  - Display Name: **`OneVPN Privacy`**
  - App / Package ID: **`app.onevpn`**
  - iOS Extensions: **`app.onevpn.tunnel`**, **`app.onevpn.widgets`**
  - iOS App Group: **`group.app.onevpn`**
  - Apple App Store Connect: Version `1.0 (1)` uploaded & cleared Export Compliance (`Internal Testers` group active).
  - Google Play Console: **`OneVPN Privacy`** created with **`Internal testing`** email list configured.
- **App Icons:** Twin-layer liquid glass shield opaque 1024×1024 RGB PNGs committed for iOS (`Light`, `Dark`, `Tinted`) and adaptive/mipmap PNGs committed for Android.
- **Real Cloudflare WARP MASQUE Engine (`core/mobile/`, MIT `Diniboy1123/usque`):**
  - Shared Go mobile bridge (`EnsureRegistered`, `StartMasqueFd`, `StartMasqueBridge`) compiled in CI via `gomobile bind` (`go get -tool golang.org/x/mobile/cmd/gobind@latest`).
  - **Android (`android/`):** `UsqueMasqueTunnelAdapter.kt` + `OneVpnService.kt` run full-tunnel WARP MASQUE (`HTTP/3` in **Full Speed**, `HTTP/2 + PQ TLS` in **Full Mask**) off the main thread when `onevpn-core.aar` is bundled; `DohDnsTunnelAdapter.kt` + `DohDnsPacket.kt` handle real RFC 8484 DoH + optional ad/tracker `NXDOMAIN` blocking in **DNS Only** (and prevent `0.0.0.0/0` blackholing when no packet engine is attached).
  - **iOS (`ios/`):** `UsqueMasqueTunnelAdapter.swift` + `PacketTunnelProvider.swift` + CI linker `tools/attach_ios_engine.py` link `OneVPNCore.xcframework` into `OneVPNTunnel` for full-tunnel MASQUE; OS-native DoH (`NEDNSOverHTTPSSettings`) runs in **DNS Only** with zero blackhole. `VPNStore.swift` reloads preferences after save, observes `.NEVPNStatusDidChange`, updates Dynamic Island Live Activities from real OS status, and keeps `includeAllNetworks = false` until full-tunnel device testing is complete.
  - **macOS (`macos/`):** Shares `ios/OneVPN/` core logic and prevents `0.0.0.0/0` blackholing when `forwardsPackets == false`. CI switched to `macos-26`.
- **Desktop Core (`core/go/`, `desktop/`) & Browser Extension (`extensions/browser/`):**
  - Zero-dependency Go loopback daemon + Control API + Windows/Linux templates and MV3 Chrome/Edge/Brave/Firefox extension with 4 optional DNS/DNR shields (off by default).
- **Secure Storage & Optional Auth:**
  - BYO profile `rawConfig` values live in Apple Keychain / AndroidKeyStore AES-256-GCM (`SecureProfileStore`).
  - Optional zero-SDK Firebase Anonymous Auth (`firebase.json` enables `anonymous` only; local SDK config files are gitignored).
- **Verified CI Status:**
  - `Android build` (`51763457498`): **PASSED** with real `onevpn-core.aar` compiled and unit tests green.
  - `Repository guardrails` (`51763457387`): **PASSED** (220 files).
  - `Desktop Core build` (`51763056134`): **PASSED**.
  - `iOS build`: `OneVPNCore.xcframework` built cleanly; fixed `PacketFlowBridge.readPacket() throws -> Data` signature in `84fb392` (`51764149464` running).
  - `macOS build`: `51763056138` running on `macos-26`.

## Mac-Free Releasing (Remote Agent or GitHub Mobile)
All Apple TestFlight & Android signing secrets are stored encrypted in GitHub Actions repository secrets (see `docs/releasing.md` for the secret names). Never commit `.jks`, `.p12`, `.p8`, Firebase configs, Team/Issuer/Key IDs, or local paths.

1. **One-tap from GitHub Mobile / Web (zero Mac needed):**
   Run the **`Release All (iOS + Android)`** workflow (`.github/workflows/release-all.yml`), enter `version` (e.g. `1.0.1`), choose `all` / `ios` / `android`, and it runs guardrails, bumps all targets, pushes to `main`, and dispatches `testflight.yml` + `android-release.yml`.
2. **From a Remote Agent or terminal:**
   ```bash
   ./tools/release.sh all --bump 1.0.1 --watch
   ./tools/release.sh status
   ```

## Guardrails (Always Run Before Pushing)
```bash
python3 tools/build_routing_lists.py --check
python3 tools/check_guardrails.py
```

## Remaining Next Steps
1. Confirm `iOS build` (`51764149464`) and `macOS build` (`51763056138`) finish green.
2. Dispatch **`Release All (iOS + Android)`** with `version: 1.0.1` to ship the real MASQUE-powered **iOS TestFlight Build 2** and **Android `v1.0.1-beta`** (signed APK + Play-ready AAB).
3. Upload the new `OneVPN-v1.0.1-release.aab` to Google Play Console **Internal testing** and test Full Speed (HTTP/3), Full Mask (HTTP/2 + PQ), DNS Only (DoH + ad/tracker blocking), LAN bypass, and per-app split tunneling on both physical phones.
