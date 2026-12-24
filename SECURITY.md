# Security Policy

## Reporting a Vulnerability

If you discover a security or privacy vulnerability in One VPN (such as a DNS/IP leak, bypass, parsing issue, or unsafe credential handling), please report it privately using **GitHub Security Advisories** on this repository rather than opening a public issue.

## Scope

- iOS client (`ios/OneVPN/`) and `NEPacketTunnelProvider` extension (`ios/OneVPNTunnel/`)
- Custom URI/config parsers (`ProtocolParser.swift`)
- Routing rules and bootstrap catalog validation (`tools/build_routing_lists.py`)
- GitHub Actions workflow security (`.github/workflows/`)

One VPN does not store user accounts, email addresses, or browsing logs.
