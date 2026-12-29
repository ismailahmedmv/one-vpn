# One VPN Desktop Companion (Windows, Linux & macOS)

One VPN Desktop pairs the zero-dependency, strictly **non-GPL** Go core (`core/go/cmd/onevpn-core`) with an embedded **Apple Liquid Glass** Light & Dark desktop console (`desktop/ui/index.html`).

## Architecture Overview

- **Loopback Control API & Desktop UI (`127.0.0.1:10809`)**
  - Strictly bound to loopback (`127.0.0.1` / `::1`) with strict localhost + MV3 browser extension (`chrome-extension://`, `moz-extension://`) origin verification.
  - Endpoints: `GET /api/status`, `POST /api/mode`, `POST /api/settings`, `POST /api/import`.
  - Serving `--ui` hosts the self-contained Liquid Glass console directly from the binary with zero external CDN requests.
- **Loopback Dual-Protocol Proxy (`127.0.0.1:10808`)**
  - Multiplexes **HTTP / HTTP CONNECT** and **SOCKS5** on a single local port for desktop apps and the One VPN MV3 browser extension.
  - Enforces optional One Browser ad & tracker filters (`blockAds`, `blockTrackers`, both **off by default**) and split-tunnel / Regional Direct / LAN bypass rules with zero destination logging.
- **Saved Settings & Profiles (`state.json`)**
  - Kept between runs in `%AppData%\onevpn` (Windows), `~/.config/onevpn` (Linux) or `~/Library/Application Support/onevpn` (macOS). Change the folder with `--state-dir`.
  - Imported profiles hold private keys. Windows encrypts them with DPAPI for your Windows account. Linux and macOS store them in a file that only your user account can read (`0600`), without extra encryption.
  - The selected mode is not saved. Each start uses `--mode`.
- **Pluggable Non-GPL Tunnel Engines (`pkg/failover.TunnelAdapter`)**
  - Ready for `usque` (`MIT` — Cloudflare WARP MASQUE), `Leaf` (`Apache-2.0`), `IPtProxy` (`MIT` — Tor WebTunnel/Snowflake), `Arti` (`MIT/Apache-2.0`), `Xray-core` (`MPL-2.0`), `Hysteria 2` (`MIT`), and `wireguard-go` (`MIT`).

---

## Windows (`Wintun` Architecture & Runner)

### Quick Start
1. Build or download `onevpn-core.exe`:
   ```powershell
   cd core\go
   go build -o ..\..\desktop\windows\onevpn-core.exe .\cmd\onevpn-core
   ```
2. Launch the Liquid Glass desktop console with the PowerShell helper:
   ```powershell
   .\desktop\windows\run-onevpn.ps1 -Mode speed
   ```
   Or pass `-Mode mask` for Full Mask (obfuscated failover + Regional Direct + automatic Traffic Padding), or `-NoOpen` to run headless in the background.

### System-Wide TUN Layer (`Wintun`)
- For system-wide packet capture beyond local HTTP/SOCKS5 proxy clients, One VPN's Windows TUN adapter integrates **`Wintun`** (`wintun.dll`, MIT / WireGuard NT architecture) driven by non-GPL adapters (`usque` MIT, `Leaf` Apache-2.0, `wireguard-go` MIT).
- Installing a system-wide Wintun interface requires an elevated Windows service (`LocalSystem` or Administrator token); running `onevpn-core.exe` unprivileged operates cleanly in loopback companion proxy + DNS-filter mode without UAC elevation.

---

## Linux (`/dev/net/tun`, `.desktop` & `systemd` User Service)

### Build & Install Binary
```bash
cd core/go
go build -o onevpn-core ./cmd/onevpn-core
install -Dm755 onevpn-core ~/.local/bin/onevpn-core
```

### Run Interactive Desktop Console
```bash
~/.local/bin/onevpn-core --ui --mode speed
```

### Desktop Entry & `systemd` User Unit
Templates are provided in `desktop/linux/`:
```bash
install -Dm644 desktop/linux/one-vpn.desktop ~/.local/share/applications/one-vpn.desktop
install -Dm644 desktop/linux/onevpn-core.service ~/.config/systemd/user/onevpn-core.service
systemctl --user daemon-reload
systemctl --user enable --now onevpn-core.service
```
Then open `http://127.0.0.1:10809/` or launch **One VPN** from your application menu.

### System-Wide TUN Layer (`/dev/net/tun`)
- Full OS-level tunneling on Linux opens `/dev/net/tun` via `CAP_NET_ADMIN` (or a dedicated privileged helper socket) paired with `Leaf` (`Apache-2.0`), `usque` (`MIT`), or `wireguard-go` (`MIT`).
- Running the user unit without `CAP_NET_ADMIN` provides the loopback HTTP/SOCKS5 proxy (`127.0.0.1:10808`), One Browser optional ad/tracker sinkhole, and MV3 browser extension companion API (`127.0.0.1:10809`) inside a hardened user sandbox (`NoNewPrivileges=yes`, `PrivateTmp=yes`).

---

## macOS Desktop Usage

- Native macOS users can run the SwiftUI `OneVPNMac` app (`macos/`, using `NEPacketTunnelProvider`) **or** run the lightweight Go companion CLI directly:
  ```bash
  cd core/go
  go build -o onevpn-core ./cmd/onevpn-core
  ./onevpn-core --ui --mode speed
  ```
- Point the One VPN browser extension (Chrome, Edge, Brave, Firefox) or CLI tools at `127.0.0.1:10808` (`HTTP` or `SOCKS5`) and control modes live via `http://127.0.0.1:10809/`.

---

## Without a Tunnel Engine

Full Speed and Full Mask need an engine binary (such as `usque`) in `--engines-dir`, in an `engines` folder next to `onevpn-core`, or on `PATH`. Without one, `onevpn-core` stays running, reports that it is not connected, and refuses proxy traffic while the kill switch is on. It never sends that traffic directly.

## Cloudflare's Terms and Registration

Routes that use Cloudflare need this device to be registered with Cloudflare, which accepts [Cloudflare's terms](https://www.cloudflare.com/application/terms/). The desktop console shows them before the first connection. Without the console, read them and start once with `--accept-cloudflare-terms`.

The registration is `usque-config.json` in the `--state-dir` folder. It holds a private key, in plain text because `usque` reads the file itself. Only your user account can read it (`0600` on Linux and macOS, your user profile's permissions on Windows). Delete it to register again.

## CLI Reference

```text
onevpn-core [flags]
  --ui                    Serve the embedded Liquid Glass desktop UI on --control-addr
  --no-open               When --ui is set, do not launch the system browser automatically
  --ui-dir string         Optional disk directory overriding the embedded index.html
  --mode string           Initial mode: off | dns | speed | mask (default "off")
  --accept-cloudflare-terms
                          You have read and accept https://www.cloudflare.com/application/terms/
  --proxy-addr string     Loopback HTTP CONNECT + SOCKS5 proxy (default "127.0.0.1:10808")
  --control-addr string   Loopback control HTTP API & UI address (default "127.0.0.1:10809")
  --version               Print version and OS/arch, then exit
```
