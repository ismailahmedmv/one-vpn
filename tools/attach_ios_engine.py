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


def attach_framework(project_yml: Path, xcframework: Path, anchor: str, marker: str, label: str) -> None:
    if not xcframework.exists():
        print(f"Skipping {marker} attachment: {xcframework} not found.")
        return

    text = project_yml.read_text(encoding="utf-8")
    if marker in text:
        print(f"{marker} already attached in {project_yml.relative_to(ROOT)}.")
        return

    if anchor not in text:
        print(f"error: could not find {label} anchor in {project_yml.relative_to(ROOT)}", file=sys.stderr)
        sys.exit(1)

    extra_deps = ""
    if "OneVPNTor.xcframework" in marker:
        extra_deps = (
            "      - sdk: Security.framework\n"
            "      - sdk: libresolv.tbd\n"
        )

    if "    dependencies:\n" in text.split(anchor, 1)[1][:60]:
        replacement = (
            anchor
            + "    dependencies:\n"
            + f"      - framework: {marker}\n"
            + "        embed: false\n"
            + extra_deps
        )
        text = text.replace(anchor + "    dependencies:\n", replacement, 1)
    else:
        replacement = (
            anchor
            + "    dependencies:\n"
            + f"      - framework: {marker}\n"
            + "        embed: false\n"
            + extra_deps
        )
        text = text.replace(anchor, replacement, 1)
    project_yml.write_text(text, encoding="utf-8")
    print(f"Attached {marker} to {label} in {project_yml.relative_to(ROOT)}.")


def main() -> int:
    is_macos = "--macos" in sys.argv[1:]
    if is_macos:
        project_yml = ROOT / "macos" / "project.yml"
        fw_dir = ROOT / "macos" / "Frameworks"
        anchor = "      - path: ../ios/OneVPNTunnel/UsqueMasqueTunnelAdapter.swift\n"
        label = "OneVPNMacTunnel"
    else:
        project_yml = PROJECT_YML
        fw_dir = ROOT / "ios" / "Frameworks"
        anchor = "      - OneVPN/Shared/TunnelCoreAdapter.swift\n"
        label = "OneVPNTunnel"

    attach_framework(project_yml, fw_dir / "OneVPNCore.xcframework", anchor, "Frameworks/OneVPNCore.xcframework", label)
    attach_framework(project_yml, fw_dir / "OneVPNTor.xcframework", anchor, "Frameworks/OneVPNTor.xcframework", label)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
