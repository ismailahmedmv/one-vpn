#!/usr/bin/env python3
"""Fast, zero-dependency repository guardrails for One VPN.

Checks:
  1. Neutral wording compliance across filenames and text files.
  2. Strict non-GPL/LGPL/AGPL license policy in build and manifest files.
  3. Zero leaked secrets, signing files, hardcoded local paths, or Apple Team IDs.
  4. Shared routing list & catalog parity via tools/build_routing_lists.py.
  5. GitHub Actions free standard runner & artifact retention-days hygiene.
"""

from __future__ import annotations

import base64
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import build_routing_lists  # noqa: E402

SKIP_DIRS = {
    ".git",
    ".build",
    ".gradle",
    "build",
    "DerivedData",
    "node_modules",
    "__pycache__",
    ".idea",
}

BINARY_EXTENSIONS = {
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".webp",
    ".icns",
    ".ico",
    ".pdf",
    ".zip",
    ".jar",
    ".aar",
    ".xcframework",
    ".car",
    ".woff",
    ".woff2",
    ".ttf",
    ".otf",
    ".xcuserstate",
    ".bin",
    ".exe",
    ".o",
    ".a",
    ".so",
    ".dylib",
    ".DS_Store",
}

FORBIDDEN_SECRET_EXTENSIONS = {
    ".p8",
    ".p12",
    ".mobileprovision",
    ".keystore",
    ".jks",
    ".pfx",
}

FORBIDDEN_SECRET_FILENAMES = {
    "LocalSigning.xcconfig",
    ".env",
    ".env.local",
}

BUILD_MANIFEST_NAMES = {
    "go.mod",
    "build.gradle.kts",
    "build.gradle",
    "settings.gradle.kts",
    "project.yml",
    "manifest.json",
    "Package.swift",
    "Cargo.toml",
    "package.json",
}

ALLOWED_RUNNERS = {
    "ubuntu-latest",
    "macos-15",
    "macos-26",
    "macos-26-intel",
    "xcode-27",
    "windows-latest",
}

# Encoded wording rules keep this script clean of restricted terms.
ENCODED_WORDING_RULES: list[tuple[str, str, tuple[str, ...]]] = [
    ("W01", "single", ("Y2hpbmE=",)),
    ("W02", "single", ("Y2hpbmVzZQ==",)),
    ("W03", "single", ("Z2Z3",)),
    ("W04", "phrase", ("Z3JlYXQ=", "ZmlyZXdhbGw=")),
    ("W05", "single", ("Y2Vuc29yc2hpcA==",)),
    ("W06", "prefix", ("YW50aQ==", "Y2Vuc29yc2hpcA==")),
    ("W07", "single", ("Y2lyY3VtdmVudGlvbg==",)),
    ("W08", "single", ("bWFpbmxhbmQ=",)),
    ("W09", "single", ("dW5saWNlbnNlZA==",)),
    ("W10", "single", ("cmVnaW1l",)),
    ("W11", "single", ("cG9saXRpY2Fs",)),
    ("W12", "phrase", ("Y29yYWw=", "YnJvd3Nlcg==")),
]


def _decode(token: str) -> str:
    return base64.b64decode(token).decode("ascii")


def compile_wording_patterns() -> list[tuple[str, list[re.Pattern[str]]]]:
    compiled: list[tuple[str, list[re.Pattern[str]]]] = []
    for rule_id, kind, encoded_parts in ENCODED_WORDING_RULES:
        parts = [_decode(p) for p in encoded_parts]
        patterns: list[re.Pattern[str]] = []
        if kind == "single":
            w = re.escape(parts[0])
            title_w = re.escape(parts[0].capitalize())
            # Word/separator boundary (avoids matching inside domain tokens like ab...com).
            patterns.append(re.compile(rf"(?:^|[^a-z]){w}(?:$|[^a-z])", re.IGNORECASE))
            # CamelCase boundary (catches e.g. bypass<TitleWord> without hitting all-lowercase domains).
            patterns.append(re.compile(rf"(?<=[a-z]){title_w}(?:$|[^a-z])"))
        elif kind == "phrase":
            w1, w2 = re.escape(parts[0]), re.escape(parts[1])
            t1, t2 = re.escape(parts[0].capitalize()), re.escape(parts[1].capitalize())
            patterns.append(re.compile(rf"(?:^|[^a-z]){w1}[\s_-]+{w2}(?:$|[^a-z])", re.IGNORECASE))
            patterns.append(re.compile(rf"(?:^|[^a-zA-Z]){t1}{t2}(?:$|[^a-z])"))
            patterns.append(re.compile(rf"(?<=[a-z]){t1}{t2}(?:$|[^a-z])"))
        elif kind == "prefix":
            p1, p2 = re.escape(parts[0]), re.escape(parts[1])
            patterns.append(re.compile(rf"(?:^|[^a-z]){p1}[\s_-]*{p2}(?:$|[^a-z])", re.IGNORECASE))
        compiled.append((rule_id, patterns))
    return compiled


def iter_repo_files() -> list[Path]:
    files: list[Path] = []
    for path in sorted(ROOT.rglob("*")):
        if any(part in SKIP_DIRS for part in path.relative_to(ROOT).parts):
            continue
        if path.is_file():
            files.append(path)
    return files


def read_text_if_text(path: Path) -> str | None:
    if path.name == ".DS_Store" or path.suffix.lower() in BINARY_EXTENSIONS:
        return None
    try:
        raw = path.read_bytes()
    except OSError:
        return None
    if b"\x00" in raw:
        return None
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return None


def check_wording(files: list[Path]) -> list[str]:
    errors: list[str] = []
    rules = compile_wording_patterns()
    for path in files:
        rel = path.relative_to(ROOT).as_posix()
        for rule_id, patterns in rules:
            if any(pat.search(rel) for pat in patterns):
                errors.append(f"[wording:{rule_id}] Restricted term in path: {rel}")
                break
        text = read_text_if_text(path)
        if text is None:
            continue
        for line_no, line in enumerate(text.splitlines(), start=1):
            for rule_id, patterns in rules:
                if any(pat.search(line) for pat in patterns):
                    errors.append(f"[wording:{rule_id}] Restricted term at {rel}:{line_no}")
                    break
    return errors


def check_licenses(files: list[Path]) -> list[str]:
    errors: list[str] = []
    gpl_re = re.compile(
        r"(?<!non-)(?<!non )(?<!no )\b(?:a|l)?gpl(?:[-_ ]?v?[123](?:\.\d+)?)?\b",
        re.IGNORECASE,
    )
    copyleft_re = re.compile(r"(?<!non-)(?<!non )(?<!no )\bcopyleft\b", re.IGNORECASE)
    gradle_meta_inf_exclude_re = re.compile(
        r"""^\s*excludes\s*\+=\s*["']/META-INF/\{AL2\.0,LGPL2\.1\}["']\s*$"""
    )
    excluded_pkgs_re = re.compile(
        r"\b(?:sing-box|sagernet|psiphon-tunnel-core|mullvadvpn-app)\b",
        re.IGNORECASE,
    )

    for path in files:
        if path.name not in BUILD_MANIFEST_NAMES:
            continue
        text = read_text_if_text(path)
        if text is None:
            continue
        rel = path.relative_to(ROOT).as_posix()
        for line_no, line in enumerate(text.splitlines(), start=1):
            if path.name in {"build.gradle.kts", "build.gradle"} and gradle_meta_inf_exclude_re.match(line):
                continue
            if gpl_re.search(line) or copyleft_re.search(line):
                errors.append(f"[license] Disallowed copyleft license reference at {rel}:{line_no}")
            if excluded_pkgs_re.search(line):
                errors.append(f"[license] Excluded GPL dependency reference at {rel}:{line_no}")
    return errors


def check_secrets_and_paths(files: list[Path]) -> list[str]:
    errors: list[str] = []
    # Build patterns dynamically so this file never triggers its own scanner.
    mac_user_path_re = re.compile(r"/" + r"Users/")
    win_user_path_re = re.compile(r"[A-Za-z]:\\" + r"Users\\", re.IGNORECASE)
    team_id_re = re.compile(r"DEVELOPMENT_TEAM\s*[:=]\s*[\"']?[A-Z0-9]{10}[\"']?(?:\s|;|$)")
    plist_team_re = re.compile(r"<key>teamID</key>\s*<string>[A-Z0-9]{10}</string>")
    pem_key_re = re.compile(r"-----BEGIN " + r"(?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----")
    token_re = re.compile(r"\b(?:ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,}|AKIA[0-9A-Z]{16})\b")

    for path in files:
        rel = path.relative_to(ROOT).as_posix()
        if path.suffix.lower() in FORBIDDEN_SECRET_EXTENSIONS or path.name in FORBIDDEN_SECRET_FILENAMES:
            errors.append(f"[secret-file] Signing or secret file must not be tracked: {rel}")
            continue

        text = read_text_if_text(path)
        if text is None:
            continue
        if plist_team_re.search(text):
            errors.append(f"[secret] Hardcoded Apple teamID in plist: {rel}")
        for line_no, line in enumerate(text.splitlines(), start=1):
            if mac_user_path_re.search(line) or win_user_path_re.search(line):
                errors.append(f"[path] Hardcoded local user path at {rel}:{line_no}")
            if team_id_re.search(line):
                errors.append(f"[secret] Hardcoded Apple DEVELOPMENT_TEAM at {rel}:{line_no}")
            if pem_key_re.search(line):
                errors.append(f"[secret] Embedded private key header at {rel}:{line_no}")
            if token_re.search(line):
                errors.append(f"[secret] Potential API token leaked at {rel}:{line_no}")
    return errors


def check_workflows() -> list[str]:
    errors: list[str] = []
    wf_dir = ROOT / ".github" / "workflows"
    if not wf_dir.exists():
        return ["[ci] Missing .github/workflows directory"]

    runs_on_re = re.compile(r"^\s*runs-on:\s*(.+?)(?:\s+#.*)?$")
    matrix_os_re = re.compile(r"^\s*(?:-\s*)?os:\s*(.+?)(?:\s+#.*)?$")
    upload_re = re.compile(r"^\s*(?:-\s*)?uses:\s*actions/upload-artifact@")
    retention_re = re.compile(r"^\s*retention-days:\s*(\d+)")

    def parse_runner_values(raw: str) -> list[str]:
        val = raw.strip()
        if val.startswith("[") and val.endswith("]"):
            return [item.strip().strip("\"'") for item in val[1:-1].split(",") if item.strip()]
        return [val.strip("\"'")]

    for wf in sorted(wf_dir.glob("*.y*ml")):
        rel = wf.relative_to(ROOT).as_posix()
        lines = wf.read_text(encoding="utf-8").splitlines()
        for idx, line in enumerate(lines, start=1):
            m_run = runs_on_re.match(line)
            if m_run:
                for runner in parse_runner_values(m_run.group(1)):
                    if not runner.startswith("${{") and runner not in ALLOWED_RUNNERS:
                        errors.append(
                            f"[ci] Non-standard runner {runner!r} at {rel}:{idx} "
                            f"(allowed: {sorted(ALLOWED_RUNNERS)})"
                        )
            m_os = matrix_os_re.match(line)
            if m_os:
                for runner in parse_runner_values(m_os.group(1)):
                    if not runner.startswith("${{") and runner not in ALLOWED_RUNNERS:
                        errors.append(
                            f"[ci] Non-standard matrix os {runner!r} at {rel}:{idx} "
                            f"(allowed: {sorted(ALLOWED_RUNNERS)})"
                        )
            if upload_re.match(line):
                # Inspect the next 10 lines for retention-days: 7 within this step.
                window = lines[idx : idx + 10]
                found_retention = None
                for sub in window:
                    if re.match(r"^\s*-\s+", sub):
                        break
                    m_ret = retention_re.match(sub)
                    if m_ret:
                        found_retention = int(m_ret.group(1))
                        break
                if found_retention != 7:
                    errors.append(
                        f"[ci] actions/upload-artifact at {rel}:{idx} must set retention-days: 7 "
                        f"(found: {found_retention})"
                    )
    return errors


def check_desktop_ui_script(path: Path) -> list[str]:
    """Parse the console's inline scripts; one syntax error disables the whole page."""
    node = shutil.which("node")
    if node is None or not path.exists():
        return []
    rel = path.relative_to(ROOT).as_posix()
    scripts = re.findall(r"<script>(.*?)</script>", path.read_text(encoding="utf-8"), re.S)
    if not scripts:
        return [f"[desktop-ui] {rel} has no inline script to check"]
    errors: list[str] = []
    for script in scripts:
        result = subprocess.run(
            [node, "--check", "-"], input=script, capture_output=True, text=True, encoding="utf-8"
        )
        if result.returncode != 0:
            detail = next(
                (line for line in result.stderr.splitlines() if "Error" in line), "syntax error"
            )
            errors.append(f"[desktop-ui] {rel}: {detail}")
    return errors


def main() -> int:
    files = iter_repo_files()
    all_errors: list[str] = []

    wording_errors = check_wording(files)
    license_errors = check_licenses(files)
    secret_errors = check_secrets_and_paths(files)
    parity_errors = [f"[parity] {e}" for e in build_routing_lists.check_parity()]
    desktop_ui = ROOT / "desktop" / "ui" / "index.html"
    embedded_ui = ROOT / "core" / "go" / "pkg" / "daemon" / "ui" / "index.html"
    if desktop_ui.exists() and embedded_ui.exists():
        if desktop_ui.read_bytes() != embedded_ui.read_bytes():
            parity_errors.append(
                "[parity] desktop/ui/index.html and core/go/pkg/daemon/ui/index.html differ"
            )
    workflow_errors = check_workflows()

    all_errors.extend(wording_errors)
    all_errors.extend(license_errors)
    all_errors.extend(secret_errors)
    all_errors.extend(parity_errors)
    all_errors.extend(workflow_errors)
    all_errors.extend(check_desktop_ui_script(desktop_ui))

    if all_errors:
        print(f"Guardrails FAILED ({len(all_errors)} issue(s)):", file=sys.stderr)
        for err in all_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        f"Guardrails PASSED across {len(files)} files "
        "(wording, non-GPL licenses, secrets/paths, routing parity, free CI runners)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
