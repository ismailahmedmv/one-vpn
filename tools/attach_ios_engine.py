#!/usr/bin/env python3
"""Attach ios/Frameworks/OneVPNCore.xcframework to OneVPNTunnel in ios/project.yml.

Run in CI right after `gomobile bind` builds the XCFramework so local `xcodegen`
invocations without Go stay clean and dependency-free.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_YML = ROOT / "ios" / "project.yml"
XCFRAMEWORK = ROOT / "ios" / "Frameworks" / "OneVPNCore.xcframework"
MARKER = "Frameworks/OneVPNCore.xcframework"


def main() -> int:
    if not XCFRAMEWORK.exists():
        print(f"Skipping OneVPNCore attachment: {XCFRAMEWORK} not found.")
        return 0

    text = PROJECT_YML.read_text(encoding="utf-8")
    if MARKER in text:
        print("OneVPNCore.xcframework already attached in ios/project.yml.")
        return 0

    anchor = "      - OneVPN/Shared/TunnelCoreAdapter.swift\n"
    if anchor not in text:
        print("error: could not find OneVPNTunnel sources anchor in ios/project.yml", file=sys.stderr)
        return 1

    replacement = (
        anchor
        + "    dependencies:\n"
        + "      - framework: Frameworks/OneVPNCore.xcframework\n"
        + "        embed: false\n"
    )
    PROJECT_YML.write_text(text.replace(anchor, replacement, 1), encoding="utf-8")
    print("Attached Frameworks/OneVPNCore.xcframework to OneVPNTunnel in ios/project.yml.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
