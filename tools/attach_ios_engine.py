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
    is_macos = "--macos" in sys.argv[1:]
    if is_macos:
        project_yml = ROOT / "macos" / "project.yml"
        xcframework = ROOT / "macos" / "Frameworks" / "OneVPNCore.xcframework"
        anchor = "      - path: ../ios/OneVPNTunnel/UsqueMasqueTunnelAdapter.swift\n"
        label = "OneVPNMacTunnel"
    else:
        project_yml = PROJECT_YML
        xcframework = XCFRAMEWORK
        anchor = "      - OneVPN/Shared/TunnelCoreAdapter.swift\n"
        label = "OneVPNTunnel"

    if not xcframework.exists():
        print(f"Skipping OneVPNCore attachment: {xcframework} not found.")
        return 0

    text = project_yml.read_text(encoding="utf-8")
    if MARKER in text:
        print(f"OneVPNCore.xcframework already attached in {project_yml.relative_to(ROOT)}.")
        return 0

    if anchor not in text:
        print(f"error: could not find {label} sources anchor in {project_yml.relative_to(ROOT)}", file=sys.stderr)
        return 1

    replacement = (
        anchor
        + "    dependencies:\n"
        + "      - framework: Frameworks/OneVPNCore.xcframework\n"
        + "        embed: false\n"
    )
    project_yml.write_text(text.replace(anchor, replacement, 1), encoding="utf-8")
    print(f"Attached Frameworks/OneVPNCore.xcframework to {label} in {project_yml.relative_to(ROOT)}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
