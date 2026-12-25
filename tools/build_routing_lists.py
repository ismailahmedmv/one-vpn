#!/usr/bin/env python3
"""Validate and sync shared One VPN routing lists and free bootstrap catalog
across iOS, Android, Go Core (when present), and Browser Extension parity checks.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_DOMAINS = ROOT / "tools" / "routing" / "regional-direct-domains.txt"
SRC_AD_DOMAINS = ROOT / "tools" / "routing" / "ad-domains.txt"
SRC_TRACKER_DOMAINS = ROOT / "tools" / "routing" / "tracker-domains.txt"
SRC_CATALOG = ROOT / "tools" / "routing" / "free-bootstrap-catalog.json"

TARGETS = [
    ROOT / "ios" / "OneVPN" / "Resources",
    ROOT / "android" / "app" / "src" / "main" / "assets",
    ROOT / "core" / "go" / "pkg" / "routing" / "lists",
    ROOT / "core" / "mobile" / "lists",
]

BROWSER_EXT_RULES_DIR = ROOT / "extensions" / "browser" / "rules"

HOST_LABEL_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")
ALLOWED_PROTOCOLS = {
    "tor-webtunnel",
    "tor-snowflake",
    "vless-reality",
    "masque",
    "vless-xhttp-cdn",
    "hysteria2",
    "wireguard",
}


def validate_domains(path: Path) -> list[str]:
    lines = path.read_text(encoding="utf-8").splitlines()
    domains: list[str] = []
    seen: set[str] = set()
    for line_no, raw in enumerate(lines, start=1):
        entry = raw.strip()
        if not entry or entry.startswith("#"):
            continue
        if entry != entry.lower():
            raise ValueError(f"{path}:{line_no}: domain must be lowercase: {entry!r}")
        if entry.startswith("www."):
            raise ValueError(f"{path}:{line_no}: drop leading www.: {entry!r}")
        if entry in seen:
            raise ValueError(f"{path}:{line_no}: duplicate domain: {entry!r}")
        labels = entry.split(".")
        if not all(HOST_LABEL_RE.match(label) for label in labels):
            raise ValueError(f"{path}:{line_no}: invalid host label in {entry!r}")
        seen.add(entry)
        domains.append(entry)
    if len(domains) < 20:
        raise ValueError(f"{path}: expected at least 20 domains, found {len(domains)}")
    return sorted(domains)


def validate_catalog(path: Path) -> dict:
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("schemaVersion") != 1:
        raise ValueError(f"{path}: schemaVersion must be 1")
    servers = data.get("servers")
    if not isinstance(servers, list) or not servers:
        raise ValueError(f"{path}: servers must be a non-empty list")
    ids: set[str] = set()
    for srv in servers:
        for field in ("id", "name", "countryCode", "city", "endpointHint", "protocols"):
            if field not in srv:
                raise ValueError(f"{path}: server missing field {field!r}: {srv}")
        sid = srv["id"]
        if sid in ids:
            raise ValueError(f"{path}: duplicate server id {sid!r}")
        ids.add(sid)
        protocols = srv["protocols"]
        if not isinstance(protocols, list) or not protocols:
            raise ValueError(f"{path}: server {sid!r} must have at least one protocol")
        invalid = set(protocols) - ALLOWED_PROTOCOLS
        if invalid:
            raise ValueError(f"{path}: server {sid!r} has unknown protocols: {sorted(invalid)}")
        if srv.get("freeTier") is not True:
            raise ValueError(f"{path}: server {sid!r} must be marked freeTier: true")
    tactics = data.get("tactics", {})
    for key in ("fullMaskFailoverOrder", "fullSpeedFailoverOrder"):
        order = tactics.get(key)
        if not isinstance(order, list) or set(order) != ALLOWED_PROTOCOLS:
            raise ValueError(f"{path}: tactics.{key} must contain all allowed protocols")
    return data


def load_canonical_payloads() -> tuple[dict[str, str], dict[str, list[str]], dict]:
    domains = validate_domains(SRC_DOMAINS)
    ad_domains = validate_domains(SRC_AD_DOMAINS)
    tracker_domains = validate_domains(SRC_TRACKER_DOMAINS)
    catalog = validate_catalog(SRC_CATALOG)

    payloads = {
        "regional-direct-domains.txt": "\n".join(domains) + "\n",
        "ad-domains.txt": "\n".join(ad_domains) + "\n",
        "tracker-domains.txt": "\n".join(tracker_domains) + "\n",
        "free-bootstrap-catalog.json": json.dumps(catalog, indent=2) + "\n",
    }
    domain_sets = {
        "regional": domains,
        "ads": ad_domains,
        "trackers": tracker_domains,
    }
    return payloads, domain_sets, catalog


def extract_dnr_domains(ruleset_path: Path) -> list[str]:
    """Extract normalized domain suffixes from a Chrome MV3 declarativeNetRequest JSON."""
    rules = json.loads(ruleset_path.read_text(encoding="utf-8"))
    if not isinstance(rules, list):
        raise ValueError(f"{ruleset_path}: expected a JSON array of DNR rules")
    found: set[str] = set()
    for rule in rules:
        if not isinstance(rule, dict):
            continue
        cond = rule.get("condition", {})
        if not isinstance(cond, dict):
            continue
        req_domains = cond.get("requestDomains")
        if isinstance(req_domains, list):
            for d in req_domains:
                if isinstance(d, str) and d.strip():
                    found.add(d.strip().lower())
        url_filter = cond.get("urlFilter")
        if isinstance(url_filter, str):
            m = re.match(r"^\|\|([a-z0-9.-]+)\^?$", url_filter.strip().lower())
            if m:
                found.add(m.group(1))
    return sorted(found)


def active_list_targets() -> list[tuple[Path, tuple[str, ...]]]:
    full_files = (
        "regional-direct-domains.txt",
        "ad-domains.txt",
        "tracker-domains.txt",
        "free-bootstrap-catalog.json",
    )
    return [(t, full_files) for t in TARGETS]


def check_parity() -> list[str]:
    """Validate canonical sources and verify all platform copies match without modifying files."""
    errors: list[str] = []
    try:
        payloads, domain_sets, _ = load_canonical_payloads()
    except Exception as exc:
        return [f"Source validation failed: {exc}"]

    for target_dir, filenames in active_list_targets():
        for filename in filenames:
            dest = target_dir / filename
            rel = dest.relative_to(ROOT)
            if not dest.exists():
                errors.append(f"Missing synced routing asset: {rel} (run python3 tools/build_routing_lists.py)")
                continue
            actual = dest.read_text(encoding="utf-8")
            if actual != payloads[filename]:
                errors.append(f"Out-of-sync routing asset: {rel} (run python3 tools/build_routing_lists.py)")

    if not BROWSER_EXT_RULES_DIR.exists():
        errors.append(
            f"Missing browser extension rules directory: {BROWSER_EXT_RULES_DIR.relative_to(ROOT)}"
        )
    else:
        ext_checks = [
            (BROWSER_EXT_RULES_DIR / "ads.json", domain_sets["ads"], "ad-domains.txt"),
            (BROWSER_EXT_RULES_DIR / "trackers.json", domain_sets["trackers"], "tracker-domains.txt"),
        ]
        for ruleset_path, expected_domains, source_name in ext_checks:
            rel = ruleset_path.relative_to(ROOT)
            if not ruleset_path.exists():
                errors.append(f"Missing browser extension ruleset: {rel}")
                continue
            try:
                actual_domains = extract_dnr_domains(ruleset_path)
            except Exception as exc:
                errors.append(f"Invalid browser extension ruleset {rel}: {exc}")
                continue
            if actual_domains != expected_domains:
                missing = sorted(set(expected_domains) - set(actual_domains))
                extra = sorted(set(actual_domains) - set(expected_domains))
                errors.append(
                    f"Browser extension ruleset {rel} out of sync with {source_name}: "
                    f"missing={missing[:5]} (total {len(missing)}), extra={extra[:5]} (total {len(extra)})"
                )

    return errors


def sync_all() -> int:
    payloads, domain_sets, catalog = load_canonical_payloads()
    targets = active_list_targets()
    for target_dir, filenames in targets:
        target_dir.mkdir(parents=True, exist_ok=True)
        for filename in filenames:
            (target_dir / filename).write_text(payloads[filename], encoding="utf-8")

    print(
        f"Validated and synced {len(domain_sets['regional'])} regional direct domains, "
        f"{len(domain_sets['ads'])} ad domains, {len(domain_sets['trackers'])} tracker domains, and "
        f"{len(catalog['servers'])} free routes to {len(targets)} targets."
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate and sync One VPN shared routing lists.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify parity across all platforms without writing files.",
    )
    args = parser.parse_args(argv)

    if args.check:
        errors = check_parity()
        if errors:
            for err in errors:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print("Routing list & catalog parity check passed across all active targets.")
        return 0

    return sync_all()


if __name__ == "__main__":
    sys.exit(main())
