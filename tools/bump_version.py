#!/usr/bin/env python3
"""Bump app version and build number across iOS, Android, macOS, and browser extension."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

IOS_PROJECT_YML = ROOT / "ios" / "project.yml"
ANDROID_GRADLE = ROOT / "android" / "app" / "build.gradle.kts"
BROWSER_MANIFEST = ROOT / "extensions" / "browser" / "manifest.json"
MACOS_PBXPROJ = ROOT / "macos" / "OneVPNMac.xcodeproj" / "project.pbxproj"

SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")


def read_current_android_version_code(text: str) -> int:
    match = re.search(r"^\s*versionCode\s*=\s*(\d+)\s*$", text, re.MULTILINE)
    if not match:
        raise ValueError(f"Could not find versionCode in {ANDROID_GRADLE.relative_to(ROOT)}")
    return int(match.group(1))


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
        required=True,
        help="Semantic version string (e.g. 1.0.1 or 1.2.0)",
    )
    parser.add_argument(
        "--build",
        type=int,
        default=None,
        help="Integer build number / versionCode (defaults to current Android versionCode + 1)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would change without modifying any files",
    )
    args = parser.parse_args()

    version = args.version.strip()
    if not SEMVER_RE.match(version):
        print(f"error: --version must match X.Y.Z (got {version!r})", file=sys.stderr)
        return 2

    if not ANDROID_GRADLE.exists():
        print(f"error: missing {ANDROID_GRADLE}", file=sys.stderr)
        return 1

    android_text = ANDROID_GRADLE.read_text(encoding="utf-8")
    current_build = read_current_android_version_code(android_text)
    next_build = args.build if args.build is not None else current_build + 1
    if next_build < 1:
        print(f"error: --build must be >= 1 (got {next_build})", file=sys.stderr)
        return 2

    updates: list[tuple[Path, str, str]] = []

    # 1. Android (build.gradle.kts)
    new_android, c_code = replace_required(
        android_text,
        r"^(\s*versionCode\s*=\s*)\d+(\s*)$",
        rf"\g<1>{next_build}\g<2>",
        "android versionCode",
    )
    new_android, c_name = replace_required(
        new_android,
        r'^(\s*versionName\s*=\s*)"[^"]*"(\s*)$',
        rf'\g<1>"{version}"\g<2>',
        "android versionName",
    )
    updates.append((ANDROID_GRADLE, new_android, f"versionName={version}, versionCode={next_build} ({c_name}+{c_code} lines)"))

    # 2. iOS (project.yml)
    if not IOS_PROJECT_YML.exists():
        print(f"error: missing {IOS_PROJECT_YML}", file=sys.stderr)
        return 1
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
                rf"\g<1>{next_build}\g<2>",
                "macOS CURRENT_PROJECT_VERSION",
            )
        else:
            c_mb = 0
        updates.append((MACOS_PBXPROJ, new_mac, f"MARKETING_VERSION={version} ({c_mm}), CURRENT_PROJECT_VERSION={next_build} ({c_mb})"))

    mode = "DRY RUN" if args.dry_run else "UPDATED"
    print(f"[{mode}] Target version: {version} (build {next_build}, previous Android versionCode: {current_build})")
    for path, content, summary in updates:
        rel = path.relative_to(ROOT).as_posix()
        if not args.dry_run:
            path.write_text(content, encoding="utf-8")
        print(f"  - {rel}: {summary}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
