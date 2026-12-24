# One VPN Browser Extension (Manifest V3)

Self-contained, MIT-licensed Manifest V3 browser extension for **Chrome, Edge, Brave, and Firefox**.

> **Scope Notice:** Browser extensions route browser traffic through the One VPN desktop companion (`onevpn-core`) or a user-configured SOCKS5/HTTPS/HTTP proxy and do **not** replace an OS-level VPN tunnel.

## Features

- **4-Detent Master Switch (`Off · DNS · Speed · Mask`)** in Apple Liquid Glass Light (default) and Dark themes, with color-coded toolbar badge and midpoint shield status.
- **Desktop Companion Sync:** Communicates strictly over loopback (`http://127.0.0.1:10809/api/status` and `POST /api/mode`) and configures browser proxy routing (`127.0.0.1:10808` or a custom proxy) with automatic LAN bypass (`<local>`, `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`).
- **4 Optional One Browser Privacy Shields (all OFF by default):**
  - `rules/ads.json` — 78 ad and pop-under domains (`block`).
  - `rules/trackers.json` — 72 analytics, social-pixel, and data-broker domains (`block`).
  - `rules/link_cleaner.json` — strips 23 tracking query parameters (`utm_*`, `fbclid`, `gclid`, `msclkid`, etc.) via `declarativeNetRequest` `queryTransform.removeParams`.
  - `rules/https_upgrade.json` — upgrades `http://` main-frame navigations to `https://` via `upgradeScheme` while exempting `localhost`, loopback, and private RFC1918 hosts.

## Loading Locally

- **Chrome / Edge / Brave:** Open `chrome://extensions`, enable **Developer mode**, click **Load unpacked**, and select `extensions/browser/`.
- **Firefox:** Open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on…**, and select `extensions/browser/manifest.json`.

## Validation & Packaging

```bash
python3 extensions/browser/validate_extension.py
```

Package a clean store-ready archive (excluding dev-only files):

```bash
(cd extensions/browser && zip -r ../../one-vpn-browser-extension-mv3.zip manifest.json background.js popup.html popup.css popup.js options.html options.css options.js icons/ rules/)
```
