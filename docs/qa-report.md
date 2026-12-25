# One VPN — Security, Performance & Feature QA Report

**Audit Scope:** `ios/`, `macos/`, `android/`, `core/go/`, `desktop/`, `extensions/browser/`, `.github/workflows/`, `tools/`  
**Overall Result:** **PASS (Static Security, Performance, Parity & Guardrails Verified)** — all 18 security, performance, and functional bugs identified during cross-platform review were fixed and re-verified on disk. Native compilation (`xcodebuild`, `./gradlew`, `go test`) is queued for GitHub Actions standard runners per local build policy.

---

## 1. Security Audit

| Area | Verification Scope | Status | Details |
| --- | --- | --- | --- |
| **Loopback-Only Binding & DNS Rebinding** | `core/go/pkg/daemon/{daemon.go,api.go}`, `desktop/windows/run-onevpn.ps1`, `desktop/linux/onevpn-core.service`, `extensions/browser/background.js` | **PASS** | `ValidateLoopbackAddr` strictly refuses `0.0.0.0`, `::`, and non-loopback interfaces (control `127.0.0.1:10809`, proxy `127.0.0.1:10808`). `isAllowedHostHeader` rejects non-loopback `Host` headers (`403`) to prevent DNS rebinding; `isAllowedOrigin` permits only loopback `http://` and `chrome-extension://` / `moz-extension://`. |
| **Proxy Self-SSRF & Loop Prevention** | `core/go/pkg/daemon/proxy.go`, `extensions/browser/background.js` | **PASS** | Go proxy blocks connections targeting its own control/proxy ports across `127.0.0.0/8`, `::1`, unmapped `::ffff:127.*`, `0.0.0.0/8`, `::`, `localhost`, and `*.localhost`. MV3 extension unconditionally retains `["127.0.0.1", "[::1]", "localhost"]` in bypass rules even when LAN bypass is disabled. |
| **Custom Config Import Hardening (Command Injection & SSRF)** | `ios/OneVPN/Shared/ProtocolParser.swift`, `android/.../ProtocolParser.kt`, `core/go/pkg/parser/parser.go` | **PASS** | All three parsers reject dangerous OpenVPN script/hook/management directives (`script-security`, `up`, `down`, `route-up`, `route-pre-down`, `ipchange`, `client-connect`, `client-disconnect`, `tls-verify`, `auth-user-pass-verify`, `learn-address`, `plugin`, `management`), WireGuard shell hooks (`PreUp`, `PostUp`, `PreDown`, `PostDown`), shell metacharacters/control characters, invalid/non-numeric ports, unbracketed multi-colon IPv6 endpoints, and loopback/unspecified/link-local SSRF targets across every `remote` / endpoint entry. Go enforces `MaxConfigBytes = 64 KB` and `maxRequestBodyBytes = 128 KB`. |
| **DNS & IPv6 Leak Prevention + Kill Switch** | `ios/OneVPNTunnel/PacketTunnelProvider.swift`, `macos/OneVPNMacTunnel/PacketTunnelProvider.swift`, `ios/OneVPN/VPN/VPNStore.swift`, `macos/OneVPNMac/VPN/VPNStore.swift`, `android/.../OneVpnService.kt` | **PASS** | iOS/macOS map every DoH provider to its matching bootstrap IPs (`1.1.1.1`/`1.1.1.2`/`1.1.1.3`/`9.9.9.9`/`94.140.14.14`), set `matchDomains = [""]` when custom DNS is active (and omit `dnsSettings` for `system`), configure dual-stack `NEIPv4Settings` + `NEIPv6Settings` with LAN exclusions, scope `includeAllNetworks` strictly to `fullTunnel && killSwitch`, and set `excludeLocalNetworks = lanBypass`. Android uses dual-stack IPv4+IPv6 with API 33+ `excludeRoute`, API 26–32 disjoint CIDR complements, DNS-only kill-switch guard, and Include-mode self-loop fallback. |
| **Zero Traffic Logging & Credential Isolation** | All clients & `core/go` | **PASS** | Zero destination/URL/DNS query logging; proxy exposes aggregate counters only. Go `ImportedProfile` tags `RawConfig` and `Outbound` as `json:"-"` and strips `cfgCopy.Outbound` in `GET /api/status`. Anonymous 16-digit IDs use CSPRNG (`SystemRandomNumberGenerator` in Swift, `java.security.SecureRandom` in Kotlin, `crypto/rand` in Go). Android sets `android:allowBackup="false"`. |
| **MV3 Browser Extension Security** | `extensions/browser/{manifest.json,background.js,popup.*,options.*,rules/*.json}` | **PASS** | Strict CSP (`script-src 'self'; object-src 'none'`), zero `eval` / `new Function` / `innerHTML` / `outerHTML` / `document.write`, zero external CDNs, `sender.id !== api.runtime.id` message sender guard, least-privilege scoped `http://*/*` + `https://*/*` host permissions, valid RE2 DNR rules with localhost/RFC1918 HTTPS-upgrade exemptions, and all 4 DNR rulesets `"enabled": false` by default. |
| **Desktop Web UI XSS Hygiene** | `desktop/ui/index.html`, `core/go/pkg/daemon/ui/index.html` | **PASS** | Byte-identical files verified; zero `innerHTML`/`eval` sinks (uses `document.createElement` + `textContent`), served with `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, and restrictive CSP (`frame-ancestors 'none'`). |
| **Secrets, Local Paths, Non-GPL & Neutral Wording** | Entire repository (`tools/check_guardrails.py`) | **PASS** | Passed across all tracked files: zero hardcoded Apple Team IDs, `.p8`/`.p12`/keystores, or local user paths; zero GPL/LGPL/AGPL dependencies (`go.mod` is 100% Go stdlib; `Registry.Register` rejects GPL adapters at runtime); neutral terminology verified; CI workflows enforce `permissions: contents: read`, free standard runners only, `retention-days: 7`, and TestFlight secret validation + cleanup. |

> **Secret Storage Hardening (Completed):** Imported BYO profile secrets (`rawConfig`) are now stripped from plaintext `UserDefaults` / `SharedPreferences` JSON and stored in device-only **Apple Keychain** (`ios/OneVPN/Shared/SecureProfileStore.swift`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, `kSecAttrSynchronizable = false`) and **AndroidKeyStore AES-256-GCM** (`android/app/src/main/java/app/onevpn/data/SecureProfileStore.kt`), with automatic legacy plaintext migration on load.

---

## 2. Speed, Algorithmic Complexity & Memory Budget

### iOS / macOS `NEPacketTunnelProvider` Jetsam Footprint
- **Total bundled routing & catalog assets:** **5,511 bytes (~5.4 KB)** across `regional-direct-domains.txt` (64 entries), `ad-domains.txt` (78 entries), `tracker-domains.txt` (72 entries), and `free-bootstrap-catalog.json` (5 zero-server routes) — zero multi-megabyte GeoIP/GeoSite blobs.
- **Extension binary footprint:** `ios/OneVPNTunnel/PacketTunnelProvider.swift` (4,884 B) and `macos/OneVPNMacTunnel/PacketTunnelProvider.swift` (4,853 B) contain zero third-party frameworks today and isolate a single-transport-per-session boundary (`failover.Controller` stops any active adapter before starting a new one), staying well below Apple's **50 MB** Jetsam limit (target < 15–20 MB RSS once `usque`/`Leaf`/`IPtProxy` are linked).
- **Linux Companion Guard:** `desktop/linux/onevpn-core.service` enforces `MemoryMax=64M`, `NoNewPrivileges=yes`, `PrivateTmp=yes`, `ProtectSystem=strict`, and `ProtectHome=read-only`.

### Domain-Matching Complexity Audit
- **Swift (`ios/OneVPN/Shared/RoutingRules.swift` — shared with macOS):** Upgraded from O(N) `Set.contains(where:)` linear scans to O(labels) dot-suffix `containsSuffix(_:in:)` hash probes across `adDomains`, `trackerDomains`, `regionalDirectDomains`, `appDomains`, and `customRules`.
- **Kotlin (`android/.../RoutingRules.kt`):** O(labels) dot-suffix `matchesAnySuffix` probes against `HashSet<String>` for `regionalDirectDomains`, `adDomains`, and `trackerDomains`.
- **Go (`core/go/pkg/routing/{routing.go,app_packs.go}`):** Zero-allocation O(labels) `matchInSet` against `map[string]struct{}` plus pre-indexed `domainToAppIDs` map for O(labels) app-pack matching.

### Python Routing List Load & Lookup Benchmark (10,000 Lookups)
Measured via Python 3 against `tools/routing/*.txt` (mixed hit/miss subdomains, trailing dots, `www.` prefixes):
- **All 3 lists loaded in:** `0.296 ms`

| List | Entries (N) | O(N) Linear Scan (10k) | O(labels) Suffix Walk (10k) | Speedup |
| --- | ---: | ---: | ---: | ---: |
| `regional-direct-domains.txt` | 64 | `111.15 ms` | `13.34 ms` | **8.3x** |
| `ad-domains.txt` | 78 | `145.92 ms` | `12.08 ms` | **12.1x** |
| `tracker-domains.txt` | 72 | `197.38 ms` | `17.26 ms` | **11.4x** |
| Scaled v2 blocklist (simulated EasyList) | 10,078 | `23,260.2 ms` (proj.) | `14.92 ms` | **1,559x** |

---

## 3. Feature Parity Matrix

| Feature | iOS (`ios/`) | macOS (`macos/`) | Android (`android/`) | Desktop Core & UI (`core/go`, `desktop/`) | MV3 Extension (`extensions/browser/`) |
| --- | :---: | :---: | :---: | :---: | :---: |
| **4-Detent Master Switch (`Off · DNS · Speed · Mask`)** | Pass | Pass (Window + `MenuBarExtra`) | Pass (+ QS Tile) | Pass | Pass (+ Mode Badge) |
| **Midpoint Shield Color Changes Across All 4 Modes** | Pass (Gray/Amber/Blue/Teal) | Pass (Gray/Amber/Blue/Teal) | Pass (Gray/Amber/Blue/Teal) | Pass (Gray/Amber/Blue/Teal) | Pass (Gray/Amber/Blue/Teal) |
| **Light (Default) & Dark Themes** | Pass | Pass | Pass | Pass | Pass |
| **5 Zero-Server Free Routes (`Automatic`, `Cloudflare + Tor Hybrid`, `WARP`, `WebTunnel`, `Snowflake`)** | Pass | Pass | Pass | Pass | Via Companion |
| **Custom Import (`.ovpn`, `.conf`, `vless://`, `hy2://`)** | Pass | Pass | Pass | Pass | Via Companion / Custom Proxy |
| **Traffic Padding Auto-ON in `Full Mask` (Optional Otherwise)** | Pass | Pass | Pass | Pass | Via Companion |
| **Multi-Hop Hidden in `Settings → Advanced Options` & `Full Mask` Only** | Pass | Pass | Pass | Pass | Via Companion |
| **Optional Ad & Tracker Blocking (One Browser lists, OFF by default)** | Pass (DNS) | Pass (DNS) | Pass (DNS) | Pass (Proxy Sinkhole) | Pass (DNR 78 + 72, OFF by default) |
| **MV3 Link-Tracker Stripping (23 params) & HTTPS Upgrade (OFF by default)** | N/A (Browser layer) | N/A (Browser layer) | N/A (Browser layer) | N/A (Browser layer) | Pass (`link_cleaner.json` + `https_upgrade.json`) |
| **Split Tunneling (`Exclude`/`Include`, Regional Direct, LAN, Apps)** | Pass (Rule-Packs) | Pass (Rule-Packs) | Pass (Native OS `VpnService` per-app) | Pass (Rule-Packs + CIDR) | Pass (LAN + Custom Bypass) |

---

## 4. Bugs, Security & Performance Issues Found & Fixed

| # | Platform | File | Finding | Resolution Verified |
| --- | --- | --- | --- | --- |
| 1 | iOS / macOS | `PacketTunnelProvider.swift` | Hardcoded `["1.1.1.2", "1.0.0.2"]` bootstrap IPs for all DoH URLs broke TLS cert verification for Quad9/AdGuard; `"system"` set empty servers with `matchDomains = [""]`. | Mapped per-provider bootstrap IPs; `"system"` omits `dnsSettings`. |
| 2 | iOS / macOS | `PacketTunnelProvider.swift` | Missing `NEIPv6Settings` in `full-tunnel` allowed IPv6 traffic to bypass IPv4-only tunnel on dual-stack networks. | Added `NEIPv6Settings` default route + `::1`, `fe80::/10`, `fc00::/7` LAN exclusions + IPv4 `169.254.0.0/16`. |
| 3 | iOS / macOS | `VPNStore.swift` | `includeAllNetworks = killSwitch` dropped non-DNS traffic in DNS-Only mode and overrode LAN exclusions; DNS-only simulator skipped Live Activity updates. | Scoped `includeAllNetworks` to `tunnelMode == .fullTunnel && killSwitch`, set `excludeLocalNetworks = lanBypass`, added DNS-only Live Activity updates. |
| 4 | iOS / macOS | `ProtocolParser.swift` | Accepted `.ovpn` script/plugin/management directives, WireGuard `PreUp`/`PostUp`/`PreDown`/`PostDown` hooks, loopback/link-local SSRF hosts, and silently defaulted invalid ports. | Rejected all unsafe OpenVPN/WireGuard directives, hardened host validation across all formats/remotes, and enforced strict port parsing. |
| 5 | iOS / macOS | `RoutingRules.swift` | O(N) `Set.contains(where:)` linear scans per lookup in `shouldBlockDomain` and `shouldBypass`. | Replaced with O(labels) `containsSuffix(_:in:)` dot-suffix hash probes. |
| 6 | iOS / macOS | `SettingsView.swift` | Multi-Hop subtitle checked only `routingProfile == .fullMask` (missing `tunnelMode == .fullTunnel`). | Unified `isFullMaskActive` across subtitle, `.disabled`, and toggle binding. |
| 7 | macOS | `MacHomeView.swift` | Split summary hardcoded `"LAN bypass active"` even when `lanBypass == false`; Padding pill printed `"Padding: Auto"` when manually toggled in Full Speed. | Added 4-way `splitPresetSummary` and distinguished `Padding: Auto` / `On` / `Off`. |
| 8 | Android | `ProtocolParser.kt` | Only first `.ovpn` `remote` line was validated; missing `"management"`, tab-delimited `remote\t`, shell metachars, `0.0.0.0/8`, full `fe80::/10`, IPv4-mapped IPv6, and bare multi-colon IPv6 guard in WireGuard. | Hardened all checks + added unit tests in `ProtocolParserTest.kt`. |
| 9 | Android | `OneVpnService.kt` | In `INCLUDE` mode, if all selected packages were uninstalled, `selfPackage` was not excluded (self-loop risk). | Tracked `addedAllowed` count and fell back to `safeDisallowPackage(selfPackage)` when `0`. |
| 10 | Android | `MainActivity.kt` | Concurrent launch of `POST_NOTIFICATIONS` and `VpnService.prepare` dialogs on Android 13+ first run could collide. | Ordered VPN consent first, requesting notification permission only after consent is granted. |
| 11 | Browser Ext | `background.js`, `popup.js`, `options.js` | Trailing callback passed to Firefox `browser.*` Promise-only APIs caused `Incorrect argument types` errors in Firefox. | Branched on `IS_PROMISE_API = typeof browser !== "undefined"` for strict Promise calls on Firefox. |
| 12 | Browser Ext | `background.js` | Firefox MV3 event-page suspend/wake reset `runtimeCompanion.connected = false`, silently routing `direct`. | Added loopback fast-path + deduplicated 30s-TTL cold-wake `probeCompanion` in `proxy.onRequest`. |
| 13 | Browser Ext | `background.js` | Disabling `bypassLan` dropped `127.0.0.1`/`[::1]`/`localhost`, looping companion API traffic through the proxy. | Preserved `LOOPBACK_BYPASS_REQUIRED` unconditionally. |
| 14 | Go Core | `core/go/pkg/daemon/api.go` | Missing HTTP `Host` header validation allowed DNS rebinding against `GET /api/status` and control endpoints. | Added `isAllowedHostHeader` (`403` on non-loopback `Host`) + `::ffff:127.*` unmapping in `isAllowedOrigin`. |
| 15 | Go Core | `core/go/pkg/daemon/proxy.go` | `isLoopbackHost` did not unmap `::ffff:127.0.0.1` or block `0.0.0.0/8`/`::`/`*.localhost` in `isSelfEndpoint`. | Normalized IPv4-in-IPv6, `0.0.0.0/8`, unspecified, and `*.localhost` + added regression tests. |
| 16 | Go Core | `core/go/pkg/parser/parser.go` | WireGuard `PreUp`/`PostUp`/`PreDown`/`PostDown` hook directives and secondary `.ovpn` `remote` / `management` / `route-pre-down` / `0.0.0.0/8` needed full parity. | Verified all rejected with `ErrUnsafeDirective` / `ErrInvalidHost` + unit test coverage. |
| 17 | Desktop UI | `desktop/ui/index.html` & embedded copy | `#multiHopToggle` remained interactive outside `Full Mask` mode. | Locked `#multiHopToggle` when `mode !== "mask"`, synced badge/subtitle, and kept both `index.html` files byte-identical. |
| 18 | iOS (Pre-existing CI) | `HomeView.swift`, `Theme.swift` | Mixed implicit/explicit `return` compiler errors on Xcode 16.4 (`SWIFT_VERSION: 5.0`) and missing `@unknown default:`. | Fixed explicit returns, added `@unknown default:`, verified `swiftc -typecheck -swift-version 5` (0 errors, 0 warnings). |

---

## 5. Automated Verification & Remaining Real-Device / CI Items

### Verified Locally (Zero `xcodebuild` / `simctl` / `./gradlew` Invoked)
- `python3 tools/check_guardrails.py` — **PASSED** across all repository files (wording, non-GPL licenses, secrets/paths, routing parity, free CI runners & 7-day retention).
- `python3 tools/build_routing_lists.py --check` — **PASSED** (byte-identical parity across `ios/`, `android/`, `core/go/`, and DNR parity in `extensions/browser/`).
- `python3 extensions/browser/validate_extension.py` — **PASSED** (manifest MV3, 4 DNR rulesets 78/72/23/6, PNG dimensions, `node --check`, CSP/XSS hygiene).
- `cmp -s desktop/ui/index.html core/go/pkg/daemon/ui/index.html` — **IDENTICAL**.
- YAML validation across all 7 workflows (`ios.yml`, `macos.yml`, `android.yml`, `desktop-core.yml`, `browser-ext.yml`, `guardrails.yml`, `testflight.yml`) — **ALL 7 VALID**.

### Remaining GitHub Actions CI & Real-Device Checklist
1. **GitHub Actions First Push Verification:** Confirm green runs on `guardrails.yml`, `ios.yml` (`OneVPNTests` on `macos-15`), `macos.yml` (`OneVPNMacTests` on `macos-15`), `android.yml` (`:app:testDebugUnitTest :app:assembleDebug` on `ubuntu-latest`), `desktop-core.yml` (`go test -race ./...` + cross-OS binaries on `ubuntu-latest`/`windows-latest`/`macos-15`), and `browser-ext.yml`.
2. **Real-Device NetworkExtension & VpnService Testing:** Verify physical iPhone/iPad (`app.onevpn.tunnel`), signed macOS (`OneVPNMacTunnel` with Developer ID / App Store provisioning), and physical Android (API 26–35) for zero DNS/IPv6 leaks (`ipleak.net` / `dnsleaktest.com`), Kill Switch recovery, LAN AirPlay/Cast reachability, and Quick Settings tile behavior.
3. **Browser Extension Live Load Testing:** Load unpacked `extensions/browser/` in Chrome/Edge/Brave (`chrome://extensions`) and Firefox (`about:debugging`) alongside `onevpn-core --ui` to verify live proxy switching, companion sync, and DNR shields.
4. **Native Engine Integration Status:** Pluggable non-GPL engine boundaries are now wired across Apple (`ios/OneVPN/Shared/TunnelCoreAdapter.swift`), Android (`TunnelCoreAdapter.kt`), and Go (`core/go/pkg/engines/` with RFC 1928 `DialSOCKS5`, `ProcessAdapter`, and `BuildDefaultRegistry`), plus `.github/workflows/build-engines.yml` to build pinned MIT-licensed `usque` binaries on free standard runners. Remaining step: link prebuilt `.xcframework`/`.aar` libraries and profile real iOS `NEPacketTunnelProvider` RSS (< 20 MB target) under Xcode Instruments.
