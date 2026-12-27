#!/usr/bin/env bash
set -euo pipefail

# Packs the files for a GitHub Release from the build artifacts of one release run.
# Usage: package_release.sh VERSION ARTIFACTS_DIR OUTPUT_DIR
# Platforms that were not built in the run are skipped.

if [ $# -ne 3 ]; then
  echo "usage: $0 VERSION ARTIFACTS_DIR OUTPUT_DIR" >&2
  exit 2
fi

VERSION="$1"
IN="$(cd "$2" && pwd)"
mkdir -p "$3"
OUT="$(cd "$3" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -d "$IN/one-vpn-android-release" ]; then
  cp "$IN"/one-vpn-android-release/* "$OUT/"
fi

if [ -d "$IN/onevpn-core-windows" ]; then
  dir="$WORK/OneVPN-v$VERSION-windows-x64"
  mkdir -p "$dir/engines"
  cp "$IN/onevpn-core-windows/onevpn-core-windows-amd64.exe" "$dir/onevpn-core.exe"
  cp "$ROOT/desktop/windows/run-onevpn.ps1" "$ROOT/LICENSE" "$dir/"
  cp "$IN/onevpn-engine-usque-windows-amd64/usque.exe" "$IN/onevpn-engine-usque-windows-amd64/usque-LICENSE.txt" "$dir/engines/"
  (cd "$WORK" && zip -qr "$OUT/$(basename "$dir").zip" "$(basename "$dir")")
fi

if [ -d "$IN/onevpn-core-linux" ]; then
  dir="$WORK/OneVPN-v$VERSION-linux-x64"
  mkdir -p "$dir/engines"
  cp "$IN/onevpn-core-linux/onevpn-core-linux-amd64" "$dir/onevpn-core"
  cp "$ROOT/desktop/linux/one-vpn.desktop" "$ROOT/desktop/linux/onevpn-core.service" "$ROOT/LICENSE" "$dir/"
  cp "$IN/onevpn-engine-usque-linux-amd64/usque" "$IN/onevpn-engine-usque-linux-amd64/usque-LICENSE.txt" "$dir/engines/"
  # Artifacts lose the executable bit.
  chmod 755 "$dir/onevpn-core" "$dir/engines/usque"
  tar -C "$WORK" -czf "$OUT/$(basename "$dir").tar.gz" "$(basename "$dir")"
fi

if [ -d "$IN/one-vpn-browser-extension-mv3" ]; then
  cp "$IN/one-vpn-browser-extension-mv3/one-vpn-browser-extension-mv3.zip" "$OUT/OneVPN-v$VERSION-browser-extension.zip"
fi

rm -f "$OUT/SHA256SUMS.txt"
(cd "$OUT" && sha256sum -- * > "$WORK/SHA256SUMS.txt")
mv "$WORK/SHA256SUMS.txt" "$OUT/SHA256SUMS.txt"
ls -lh "$OUT"
