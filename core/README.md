# One VPN Tunnel Core Contract

One VPN keeps its shipping mobile binaries **non-GPL**. Planned core engines:

- **`usque` (`MIT`)** — clean-room Cloudflare WARP **MASQUE (`CONNECT-IP` RFC 9484 over HTTP/3 + QUIC)** client for **Full Speed** mode, buildable via `gomobile bind`.
- **`Leaf` (`Apache-2.0`)** — lightweight Rust TUN/proxy router suited to iOS's tight NetworkExtension memory budget.
- **`IPtProxy` (`MIT`) / `Arti` (`MIT / Apache-2.0`)** — Tor pluggable transports (`WebTunnel` HTTPS and `Snowflake` WebRTC) for **Full Mask** mode.
- **`Xray-core` (`MPL-2.0`)**, **`Hysteria 2` (`MIT`)**, **`wireguard-go` (`MIT`)** — optional BYO custom profile transports.
- **`Maybenot` (`MIT / Apache-2.0`)** — v2 candidate for DAITA-style traffic-analysis padding.

### iOS Memory Budget Lesson (`orbot-apple`)
Apple enforces a strict **50 MB** Jetsam limit inside `NEPacketTunnelProvider`. Never run multiple Go runtimes simultaneously in the extension; instantiate only the single active transport for the session, keep domain lists compact (~1 KB rather than full GeoIP/GeoSite blobs), and configure conservative Go GC/memory limits (`GOMEMLIMIT`/`GOGC`) when embedding Go-based transports.

`sing-box`, `psiphon-tunnel-core`, and `mullvadvpn-app` are **GPL-3.0** and are **not** linked or copied into this repository (ideas only).

See [`schemas/tunnel-config.schema.json`](schemas/tunnel-config.schema.json) for the JSON contract handed from the host apps to `TunnelCoreAdapter`.
