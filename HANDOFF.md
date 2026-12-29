# One VPN — Agent Handoff Guide

Quick orientation for any AI coding assistant or developer continuing work in this repository.

## Architecture & License Policy

- **Goal:** Zero-server, free, multi-platform privacy & tunneling app across `ios/`, `macos/`, `android/`, `core/mobile/`, `core/go/`, `desktop/`, and `browser/`.
- **Strict non-GPL policy:** Zero GPL/LGPL/AGPL shipping dependencies (`usque` MIT, `wireguard-go` MIT, Go stdlib, Apache-2.0/MIT mobile libraries).
- **Zero-server default:** Free modes (`DNS Only`, `Full Speed`, `Full Mask`) use Cloudflare WARP MASQUE (anycast, automatic nearest edge datacenter). Users who need a specific country import WireGuard `.conf`/QR, OpenVPN `.ovpn`, `vless://`, or `hysteria2://` configs under **Servers → My Profiles**.
- **Cloudflare's terms:** registering a device accepts them, so the phone and Mac apps ask before the first connection that uses Cloudflare. When the date on the terms changes, update `VERSION` in `CloudflareTerms.kt` and `version` in `CloudflareTerms.swift`. The live test in `core/mobile` registers a device only when the person who starts the workflow accepts the terms.
- **Desktop registration:** `usque_register.go` registers the device before the first connection, once the user has accepted Cloudflare's terms (`CloudflareTermsVersion` in `daemon.go`, also in `index.html`). Tests use a stand-in engine and never contact Cloudflare.
- **Shared defaults:**
  - Apple appearance defaults to **System** (`AppTheme.system`, following device Light/Dark mode) with `System | Light | Dark` in Settings.
  - **Regional Direct** bypass defaults to **`false`** across iOS, macOS, Android, and Desktop Core/UI.
  - Traffic padding activates automatically in **Full Mask** mode.

## Mandatory Pre-Push Checks

Run this before every push. It runs the three required checks (`tools/check_guardrails.py`, `tools/build_routing_lists.py --check`, and that both desktop `index.html` files are the same) and the tests your changes need, and prints one line for each:

```bash
python3 checks/before_push.py
```

After the push, read the tests on GitHub with `python3 checks/ci_report.py --pr <number>` (or `--branch main`, `--run <id>`) instead of opening logs. It prints details only for failures. `--rerun-dropped` starts Mac jobs again that never got a machine. `checks/README.md` lists what is scripted and what is not.

- `check_guardrails.py` enforces wording rules, non-GPL license compliance, no committed secrets/local paths, routing list parity, and free-tier GitHub-hosted CI runners.
- Keep `desktop/ui/index.html` and `core/go/pkg/daemon/ui/index.html` byte-identical whenever editing Desktop UI.
- Regenerate `ios/OneVPN.xcodeproj` with `(cd ios && xcodegen generate)` after editing `ios/project.yml`.

## Current Release & CI State

- **Android (`app.onevpn`):**
  - `1.0.4 (6)` is published on Google Play Internal Testing.
  - Default store listing is saved as a draft (do not submit publicly to Production unless explicitly requested).
- **iOS (`app.onevpn`, `app.onevpn.tunnel`, `app.onevpn.widgets`, App Group `group.app.onevpn`):**
  - `1.0.2 (4)` cleared Export Compliance on TestFlight (confirmed `OneVPNTunnel` registers WARP and creates `usque-config.json` on device).
  - `1.0.3 (5)` builds via `.github/workflows/testflight.yml` (`xcode-27`) with:
    - `PacketFlowBridge` `NSCondition` rewrite + fresh bridge per `start(with:)` in `ios/OneVPNTunnel/UsqueMasqueTunnelAdapter.swift` (fixes permanently-stopped bridge bug on `Full Speed` / `Full Mask` / `WireGuard`).
    - Stop-before-start mode switching, `reconnectIfActive()`, `excludeAPNs`/`excludeCellularServices`, and `TunnelStatusStore` error surfacing in `ios/OneVPN/VPN/VPNStore.swift`.
    - `resolveIPv4OrIPv6Literal` and cleaned `excludedRoutes` (dropping `127.0.0.0/8`, `::1/128`, `fe80::/10`, and conditional `172.16.0.0/12`) in `ios/OneVPNTunnel/PacketTunnelProvider.swift` & `macos/OneVPNMacTunnel/PacketTunnelProvider.swift`.
    - Pooled 2048 B buffers in `core/mobile/padding.go` for Apple's 50 MiB extension ceiling.
    - **Settings → Verify Connection** trace checker (`https://1.1.1.1/cdn-cgi/trace`).
    - Default **System** appearance (`ce32dc9`).
  - Commit `01152c5` disabled **Regional Direct** bypass by default across all platforms (include in the next iOS build bump).
- **Releases:** `.github/workflows/release-all.yml` (**Release**) or `./tools/release.sh testers` does the whole test release, and `public-release.yml` takes a tested version to the public after one yes from the owner. Read `docs/releasing.md` first. It calls the CI workflows, so a new test workflow needs a `workflow_call` trigger, its own concurrency prefix, and a job listed under `gate`.
- **CI & On-Demand E2E Workflows:**
  - Use free GitHub-hosted runners only (`ubuntu-latest`, `windows-latest`, `macos-15`, `macos-26-intel`, `xcode-27`). Note that `xcode-27` handles one job smoothly at a time; concurrent Apple jobs can hit the 15-minute queue timeout.
  - `.github/workflows/builds.yml` runs on every pull request and push to `main`. iPhone and Android build first; Mac, Windows, Linux, Tor and the browser extension start when both have finished, even if one failed. `tools/changed_builds.py` holds the paths that decide which builds a change needs, so add new paths there and not in the called workflows.
  - The iPhone and Mac app tests must pass on `macos-26-intel` (Xcode 26) to merge, and on `xcode-27` before every release: `release-all.yml` runs them there and stops if they don't pass. `testflight.yml` can only be started by `release-all.yml`.
  - GitHub drops a Mac job that waits too long for a machine (after 1 to 6 hours on 27 December 2026) ("not acquired by Runner"). It shows as cancelled and its run as failed: re-run it. Every push to a pull request restarts its place in the Mac queue, so push fixes together.
  - `.github/workflows/e2e-emulator.yml` (`workflow_dispatch`):
    1. `live-vpn-core-e2e` (`ubuntu-latest`): `go mod tidy && go test -tags=livevpn -v -run TestLive .` in `core/mobile`.
    2. `android-emulator-e2e` (`ubuntu-latest`, KVM): builds `onevpn-core.aar` + debug APK, boots Android 14 (`pixel_6`), checks launch & 4-state switch labels (`Off`, `DNS`, `Speed`, `Mask`), uploads screenshot artifact.
    3. `ios-simulator-ui-e2e` (`xcode-27`): runs `OneVPNUITests` on iOS Simulator (note: Apple does not run `NEPacketTunnelProvider` in Simulator).

- **Leak and kill switch tests:** `core/go/pkg/daemon/leak_test.go` (desktop), `core/mobile/leak_test.go` (Tor/SOCKS tunnel) and `.github/workflows/android-kill-switch.yml` (`KillSwitchLeakTest.kt` on an emulator, with a made-up WireGuard profile).

- **Update tests (profiles, rules and settings survive an update):**
  - `UpdateKeepsDataTest.kt` (Android), `UpdateKeepsDataTests.swift` (iOS and macOS), `core/go/pkg/daemon/store_test.go` (desktop) and `extensions/browser/tests/` load data written exactly as released versions saved it.
  - `.github/workflows/android-update.yml` installs v1.0.9 and v1.2.0 on an emulator and updates them to the current commit. Add each new release to `OLD_VERSIONS`.
  - When you rename or restructure a saved key, migrate the old one and add a fixture. Never edit an existing fixture to make a test pass.
- **Screen tests (every screen in light and dark, accessibility, random taps):**
  - Desktop UI and browser extension: `cd tests/web && npm ci && npm test` (Chromium), run by `web-screens.yml` from `builds.yml`.
  - Android: `ScreenTest.kt` and `tools/e2e_android_screens.sh`, run on an emulator by `android-screens.yml`.
  - iOS: `ios/OneVPNUITests/ScreenTests.swift`, run by `ios.yml`. macOS: `macos/OneVPNMacUITests/`, run by `macos.yml`. Both run on `xcode-27` only: before every release, or by hand (Actions > iOS build or macOS build > `xcode-27`) after a change to iPhone or Mac screens. On the Intel Mac they time out: the iPhone Simulator is too slow there, and for the Mac app the cause is unknown (the app itself is idle). So there the Mac app only has to start and stay open.
  - A failed random tap run prints its `SEED`; set it to repeat the same taps. Each job uploads its screenshots.
  - These builds must never contain a working Cloudflare engine: the first connection registers a device and accepts Cloudflare's terms.

## USB Device Diagnostics

Start with `python3 checks/phone_check.py android` or `python3 checks/phone_check.py iphone --expect fast`. The commands below are for finding the cause of a failure.

### iPhone (`xcrun devicectl`)
Find the paired device UDID with `xcrun devicectl list devices`, then:

```bash
# Running OneVPN processes (OneVPN, OneVPNTunnel, OneVPNWidgets)
xcrun devicectl device info processes --device <UDID> | grep -i onevpn

# Live tunnel status (written by 1.0.3+)
xcrun devicectl device copy from --device <UDID> \
  --domain-type appGroupDataContainer --domain-identifier group.app.onevpn \
  --source Library/Caches/tunnel-status.json --destination /tmp/tunnel-status.json

# Verify WARP registration file exists
xcrun devicectl device info files --device <UDID> \
  --domain-type appDataContainer --domain-identifier app.onevpn.tunnel \
  --subdirectory "Library/Application Support"

# Screenshot & crash/Jetsam check
xcrun devicectl device capture screenshot --device <UDID> --destination /tmp/iphone.png
xcrun devicectl device info files --device <UDID> --domain-type systemCrashLogs | grep -i onevpn
```

### Android (`adb`)
Verify all 4 modes (`Off`, `DNS`, `Speed`, `Mask`) and check `https://1.1.1.1/cdn-cgi/trace` reports `warp=on` and `kex=X25519MLKEM768` in Full Speed / Full Mask (and `warp=off` in DNS Only / Off).

## Security & Secrets Rules

- Never commit API keys, signing certificates (`.p8`, `.p12`, `.jks`), provisioning profiles, or Firebase configs (`GoogleService-Info.plist`, `google-services.json`). All release secrets live in GitHub Actions Secrets or gitignored local files.
- Never include browsing domains, DNS queries, or credentials in `tunnel-status.json` or logs.
- Avoid automating logins or rapid clicks on Apple/Google developer web consoles.
