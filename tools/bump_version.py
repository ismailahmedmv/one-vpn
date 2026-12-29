#!/usr/bin/env python3
"""Bump app version and build number across iOS, Android, macOS, desktop, and browser extension.

Two numbers go with a version:
- The build number people see starts at 1 for each new version: 1.3.0 (1), 1.3.0 (2), 1.3.1 (1).
- The store number only goes up. Google Play (versionCode) and the Mac App Store (CFBundleVersion)
  refuse a lower one, even for a new version, so their apps show the build number from a second field.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

IOS_PROJECT_YML = ROOT / "ios" / "project.yml"
ANDROID_GRADLE = ROOT / "android" / "app" / "build.gradle.kts"
BROWSER_MANIFEST = ROOT / "extensions" / "browser" / "manifest.json"
MACOS_PROJECT_YML = ROOT / "macos" / "project.yml"
DESKTOP_DAEMON = ROOT / "core" / "go" / "pkg" / "daemon" / "daemon.go"
MACOS_PBXPROJ = ROOT / "macos" / "OneVPNMac.xcodeproj" / "project.pbxproj"

SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")


def read_current_android_version_code(text: str) -> int:
    match = re.search(r"^\s*versionCode\s*=\s*(\d+)\s*$", text, re.MULTILINE)
    if not match:
        raise ValueError(f"Could not find versionCode in {ANDROID_GRADLE.relative_to(ROOT)}")
    return int(match.group(1))


def read_current_version(text: str) -> str:
    match = re.search(r'^\s*versionName\s*=\s*"(\d+\.\d+\.\d+)"\s*$', text, re.MULTILINE)
    if not match:
        raise ValueError(f"Could not find versionName in {ANDROID_GRADLE.relative_to(ROOT)}")
    return match.group(1)


def read_project_build_number(path: Path) -> int:
    found = re.findall(
        r'^\s*CURRENT_PROJECT_VERSION:\s*"?(\d+)"?\s*$',
        path.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    if not found:
        raise ValueError(f"Could not find CURRENT_PROJECT_VERSION in {path.relative_to(ROOT)}")
    return max(int(value) for value in found)


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def next_patch(version: str) -> str:
    major, minor, patch = version_key(version)
    return f"{major}.{minor}.{patch + 1}"


def replace_required(
    text: str,
    pattern: str,
    replacement: str,
    label: str,
    min_count: int = 1,
) -> tuple[str, int]:
    new_text, count = re.subn(pattern, replacement, text, flags=re.MULTILINE)
    if count < min_count:
        raise ValueError(f"Expected at least {min_count} match(es) for {label}, found {count}")
    return new_text, count


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Bump One VPN version and build number across all client targets."
    )
    parser.add_argument(
        "--version",
        default="",
        help="Semantic version string (e.g. 1.0.1). Defaults to the next patch version",
    )
    parser.add_argument(
        "--build",
        type=int,
        default=None,
        help="Build number people see (defaults to 1 for a new version, or one more for the same version)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would change without modifying any files",
    )
    args = parser.parse_args()

    if not ANDROID_GRADLE.exists():
        print(f"error: missing {ANDROID_GRADLE}", file=sys.stderr)
        return 1

    android_text = ANDROID_GRADLE.read_text(encoding="utf-8")
    current_version = read_current_version(android_text)
    version = args.version.strip() or next_patch(current_version)
    if not SEMVER_RE.fullmatch(version):
        print(f"error: --version must match X.Y.Z (got {version!r})", file=sys.stderr)
        return 2
    if version_key(version) < version_key(current_version):
        print(f"error: {version} is lower than the current version {current_version}", file=sys.stderr)
        return 2

    for path in (IOS_PROJECT_YML, MACOS_PROJECT_YML):
        if not path.exists():
            print(f"error: missing {path}", file=sys.stderr)
            return 1
    current_build = read_project_build_number(IOS_PROJECT_YML)
    lowest_build = current_build + 1 if version == current_version else 1
    next_build = args.build if args.build is not None else lowest_build
    if next_build < lowest_build:
        print(f"error: --build must be {lowest_build} or higher for {version} (got {next_build})", file=sys.stderr)
        return 2
    store_build = 1 + max(
        read_current_android_version_code(android_text),
        read_project_build_number(MACOS_PROJECT_YML),
    )

    updates: list[tuple[Path, str, str]] = []

    # 1. Android (build.gradle.kts)
    new_android, c_code = replace_required(
        android_text,
        r"^(\s*versionCode\s*=\s*)\d+(\s*)$",
        rf"\g<1>{store_build}\g<2>",
        "android versionCode",
    )
    new_android, c_build = replace_required(
        new_android,
        r'^(\s*buildConfigField\("int", "BUILD_NUMBER", )"\d+"(\)\s*)$',
        rf'\g<1>"{next_build}"\g<2>',
        "android BUILD_NUMBER",
    )
    new_android, c_name = replace_required(
        new_android,
        r'^(\s*versionName\s*=\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "android versionName",
    )
    updates.append((ANDROID_GRADLE, new_android, f"versionName={version}, versionCode={store_build}, BUILD_NUMBER={next_build} ({c_name}+{c_code}+{c_build} lines)"))

    # 2. iOS (project.yml)
    ios_text = IOS_PROJECT_YML.read_text(encoding="utf-8")
    new_ios, c_im = replace_required(
        ios_text,
        r'^(\s*MARKETING_VERSION:\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "iOS MARKETING_VERSION",
    )
    if re.search(r"^\s*CURRENT_PROJECT_VERSION:", new_ios, re.MULTILINE):
        new_ios, c_ib = replace_required(
            new_ios,
            r'^(\s*CURRENT_PROJECT_VERSION:\s*)"[^"]*"(\s*)$',
            rf'\g<1>"{next_build}"\g<2>',
            "iOS CURRENT_PROJECT_VERSION",
        )
    else:
        c_ib = 0
    updates.append((IOS_PROJECT_YML, new_ios, f"MARKETING_VERSION={version} ({c_im}), CURRENT_PROJECT_VERSION={next_build} ({c_ib})"))

    # 3. Browser extension (manifest.json)
    if not BROWSER_MANIFEST.exists():
        print(f"error: missing {BROWSER_MANIFEST}", file=sys.stderr)
        return 1
    manifest_text = BROWSER_MANIFEST.read_text(encoding="utf-8")
    new_manifest, c_mv = replace_required(
        manifest_text,
        r'^(\s*"version":\s*)"[^"]*"(,?\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "browser extension manifest version",
    )
    updates.append((BROWSER_MANIFEST, new_manifest, f'version="{version}" ({c_mv})'))

    # 4. macOS (project.pbxproj) — update if present
    if MACOS_PBXPROJ.exists():
        mac_text = MACOS_PBXPROJ.read_text(encoding="utf-8")
        new_mac, c_mm = replace_required(
            mac_text,
            r"^(\s*MARKETING_VERSION\s*=\s*)[^;]+(;.*)$",
            rf"\g<1>{version}\g<2>",
            "macOS MARKETING_VERSION",
        )
        if re.search(r"^\s*CURRENT_PROJECT_VERSION\s*=", new_mac, re.MULTILINE):
            new_mac, c_mb = replace_required(
                new_mac,
                r"^(\s*CURRENT_PROJECT_VERSION\s*=\s*)[^;]+(;.*)$",
                rf"\g<1>{store_build}\g<2>",
                "macOS CURRENT_PROJECT_VERSION",
            )
        else:
            c_mb = 0
        new_mac, _ = replace_required(
            new_mac,
            r"^(\s*ONEVPN_BUILD_NUMBER\s*=\s*)[^;]+(;.*)$",
            rf"\g<1>{next_build}\g<2>",
            "macOS ONEVPN_BUILD_NUMBER",
        )
        updates.append((MACOS_PBXPROJ, new_mac, f"MARKETING_VERSION={version} ({c_mm}), CURRENT_PROJECT_VERSION={store_build} ({c_mb}), ONEVPN_BUILD_NUMBER={next_build}"))

    # 5. macOS source project (project.pbxproj is generated from it)
    new_mac_yml, c_ym = replace_required(
        MACOS_PROJECT_YML.read_text(encoding="utf-8"),
        r'^(\s*MARKETING_VERSION:\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "macOS project.yml MARKETING_VERSION",
    )
    new_mac_yml, c_yb = replace_required(
        new_mac_yml,
        r'^(\s*CURRENT_PROJECT_VERSION:\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{store_build}"\g<2>',
        "macOS project.yml CURRENT_PROJECT_VERSION",
    )
    new_mac_yml, _ = replace_required(
        new_mac_yml,
        r'^(\s*ONEVPN_BUILD_NUMBER:\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{next_build}"\g<2>',
        "macOS project.yml ONEVPN_BUILD_NUMBER",
    )
    updates.append((MACOS_PROJECT_YML, new_mac_yml, f"MARKETING_VERSION={version} ({c_ym}), CURRENT_PROJECT_VERSION={store_build} ({c_yb}), ONEVPN_BUILD_NUMBER={next_build}"))

    # 6. Desktop core (Windows and Linux)
    if not DESKTOP_DAEMON.exists():
        print(f"error: missing {DESKTOP_DAEMON}", file=sys.stderr)
        return 1
    new_daemon, c_dv = replace_required(
        DESKTOP_DAEMON.read_text(encoding="utf-8"),
        r'^(\s*Version\s*=\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "desktop core Version",
    )
    updates.append((DESKTOP_DAEMON, new_daemon, f'Version="{version}" ({c_dv})'))

    mode = "DRY RUN" if args.dry_run else "UPDATED"
    print(f"[{mode}] Target version: {version} (build {next_build}, store number {store_build}, previous {current_version} build {current_build})")
    for path, content, summary in updates:
        rel = path.relative_to(ROOT).as_posix()
        if not args.dry_run:
            with path.open("w", encoding="utf-8", newline="\n") as handle:
                handle.write(content)
        print(f"  - {rel}: {summary}")

    # Lets a GitHub Actions step read the chosen numbers.
    github_output = os.environ.get("GITHUB_OUTPUT")
    if github_output:
        with open(github_output, "a", encoding="utf-8") as handle:
            handle.write(f"version={version}\nbuild={next_build}\n")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
