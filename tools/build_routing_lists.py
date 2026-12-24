#!/usr/bin/env python3
"""Validate and copy shared One VPN routing lists and free bootstrap catalog
into both iOS and Android resources so both apps stay byte-for-byte identical.
"""

from __future__ import annotations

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
]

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


def main() -> int:
    domains = validate_domains(SRC_DOMAINS)
    ad_domains = validate_domains(SRC_AD_DOMAINS)
    tracker_domains = validate_domains(SRC_TRACKER_DOMAINS)
    catalog = validate_catalog(SRC_CATALOG)

    domain_payload = "\n".join(domains) + "\n"
    ad_payload = "\n".join(ad_domains) + "\n"
    tracker_payload = "\n".join(tracker_domains) + "\n"
    catalog_payload = json.dumps(catalog, indent=2) + "\n"

    for target_dir in TARGETS:
        target_dir.mkdir(parents=True, exist_ok=True)
        (target_dir / "regional-direct-domains.txt").write_text(domain_payload, encoding="utf-8")
        (target_dir / "ad-domains.txt").write_text(ad_payload, encoding="utf-8")
        (target_dir / "tracker-domains.txt").write_text(tracker_payload, encoding="utf-8")
        (target_dir / "free-bootstrap-catalog.json").write_text(catalog_payload, encoding="utf-8")

    print(
        f"Validated and synced {len(domains)} regional direct domains, "
        f"{len(ad_domains)} ad domains, {len(tracker_domains)} tracker domains, and "
        f"{len(catalog['servers'])} free routes to {len(TARGETS)} targets."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
