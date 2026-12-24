# One VPN Shared Non-GPL Core

One VPN keeps all shipping mobile and desktop binaries strictly **non-GPL** (`MIT`, `Apache-2.0`, `MPL-2.0`, `BSD`, or Go standard library).

## Go Core Module (`core/go/`)

`core/go/` is a **zero-external-dependency Go 1.22+** module (`module github.com/ismailahmedmv/one-vpn/core/go`) that cross-compiles hermetically for **Linux, Windows, and macOS**.

### Packages

- `pkg/config` — Strongly typed configuration contract matching [`schemas/tunnel-config.schema.json`](schemas/tunnel-config.schema.json), including `full-speed` / `full-mask` routing profiles, `EffectiveTrafficPadding()` (automatically `true` in `full-mask` + `full-tunnel`), `EffectiveMultiHop()` (enabled only in `full-mask` + `full-tunnel`), and optional One Browser DNS filter flags (`BlockAds`, `BlockTrackers`, both `false` by default).
- `pkg/parser` — Clean, allocation-lean parser for user-imported `vless://`, `hysteria2://` / `hy2://`, WireGuard INI (`.conf`), and OpenVPN (`.ovpn`) configurations with strict host/port/size validation and zero shell execution.
- `pkg/routing` — Embeds synced `regional-direct-domains.txt`, `ad-domains.txt`, `tracker-domains.txt`, and `free-bootstrap-catalog.json` (plus optional file-path loaders) and evaluates `ShouldBypass(...)`, `ShouldBlockDomain(...)`, and `IsPrivateIPv4(...)` in **O(labels)** constant time with exact parity to iOS and Android.
- `pkg/failover` — Implements `Full Speed` and `Full Mask` protocol failover ladders, last-known-good replay, and the `TunnelAdapter` plug-in interface (enforcing non-GPL adapter license checks at registration).
- `pkg/daemon` — Loopback-only Control HTTP API (`127.0.0.1:10809`: `GET /api/status`, `POST /api/mode`, `POST /api/settings`, `POST /api/import`, strict localhost & browser-extension CORS checks) and loopback dual-protocol HTTP CONNECT / SOCKS5 proxy listener (`127.0.0.1:10808`) enforcing `ShouldBlockDomain` and `ShouldBypass`.
- `cmd/onevpn-core` — Cross-platform CLI & desktop companion daemon (`--ui`, `--mode off|dns|speed|mask`, `--proxy-addr`, `--control-addr`, `--version`).

### Build & Test

```bash
cd core/go
go test -race ./...
go build -o onevpn-core ./cmd/onevpn-core
./onevpn-core --ui --mode speed
```

## Pluggable Non-GPL Tunnel Engines

`pkg/failover.TunnelAdapter` provides the clean plug-in boundary for approved non-GPL engines:

- **`usque` (`MIT`)** — Clean-room Cloudflare WARP **MASQUE (`CONNECT-IP` RFC 9484 over HTTP/3 + QUIC)** client for **Full Speed** mode, buildable via `gomobile bind` or desktop Go integration.
- **`Leaf` (`Apache-2.0`)** — Lightweight Rust TUN/proxy router suited to tight memory budgets.
- **`IPtProxy` (`MIT`) / `Arti` (`MIT / Apache-2.0`)** — Tor pluggable transports (`WebTunnel` HTTPS and `Snowflake` WebRTC) for **Full Mask** mode.
- **`Xray-core` (`MPL-2.0`)**, **`Hysteria 2` (`MIT`)**, **`wireguard-go` (`MIT`)** — Optional BYO custom profile transports.
- **`Maybenot` (`MIT / Apache-2.0`)** — Candidate for DAITA-style traffic-analysis padding.

### iOS Memory Budget Lesson (`orbot-apple`)
Apple enforces a strict **50 MB** Jetsam limit inside `NEPacketTunnelProvider`. Never run multiple Go runtimes simultaneously in the extension; instantiate only the single active transport for the session (enforced by `failover.Controller`), keep domain lists compact (~1–3 KB rather than full GeoIP/GeoSite blobs), and configure conservative Go GC/memory limits (`GOMEMLIMIT`/`GOGC`) when embedding Go-based transports.

`sing-box`, `psiphon-tunnel-core`, and `mullvadvpn-app` are **GPL-3.0** and are **not** linked or copied into this repository.

See [`schemas/tunnel-config.schema.json`](schemas/tunnel-config.schema.json) for the shared JSON contract and [`../desktop/README.md`](../desktop/README.md) for Windows, Linux, and macOS desktop usage.
