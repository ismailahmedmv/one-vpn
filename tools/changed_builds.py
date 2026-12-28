#!/usr/bin/env python3
"""Print which builds the changes since a commit need, as name=true or name=false lines.

Used by .github/workflows/builds.yml:  changed_builds.py BASE_COMMIT
If the changes can't be worked out, every build is picked.
"""

from __future__ import annotations

import subprocess
import sys
from fnmatch import fnmatchcase

# "*" also matches "/", so "ios/*" is everything below ios/.
PATHS = {
    "ios": ["ios/*", "core/mobile/*", "core/tor/*", "tools/*", ".github/workflows/ios.yml"],
    "android": ["android/*", "core/mobile/*", "core/tor/*", "tools/*", ".github/workflows/android.yml"],
    "macos": [
        "macos/*",
        "tools/*mac_icon*",
        "ios/OneVPN/Shared/*",
        "ios/OneVPN/Settings/*",
        "ios/OneVPN/VPN/ServerCatalog.swift",
        "ios/OneVPN/Resources/*",
        "core/tor/*",
        ".github/workflows/macos.yml",
    ],
    "desktop": ["core/*", "desktop/*", "tools/*", ".github/workflows/desktop-core.yml"],
    "tor": ["core/tor/*", "core/mobile/socks_tun*.go", "core/mobile/go.mod", ".github/workflows/tor-core.yml"],
    "browser": [
        "extensions/browser/*",
        "tools/routing/ad-domains.txt",
        "tools/routing/tracker-domains.txt",
        ".github/workflows/browser-ext.yml",
    ],
    "web": [
        "core/go/*",
        "desktop/ui/*",
        "extensions/browser/*",
        "tests/web/*",
        ".github/workflows/web-screens.yml",
    ],
}
# A change to how builds are picked or ordered runs them all.
EVERYTHING = [".github/workflows/builds.yml", "tools/changed_builds.py"]


def matches(files: list[str], patterns: list[str]) -> bool:
    return any(fnmatchcase(name, pattern) for name in files for pattern in patterns)


def pick(files: list[str] | None) -> dict[str, bool]:
    """Say for each build whether these changed files need it. None means unknown."""
    if files is None or matches(files, EVERYTHING):
        return dict.fromkeys(PATHS, True)
    return {build: matches(files, patterns) for build, patterns in PATHS.items()}


def changed_since(base: str) -> list[str] | None:
    if not base:
        return None
    # --no-renames lists a moved file under its old path too.
    result = subprocess.run(
        ["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"],
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        print(result.stderr, file=sys.stderr)
        return None
    return [name for name in result.stdout.split("\0") if name]


if __name__ == "__main__":
    for build, needed in pick(changed_since(sys.argv[1] if len(sys.argv) > 1 else "")).items():
        print(f"{build}={str(needed).lower()}")
