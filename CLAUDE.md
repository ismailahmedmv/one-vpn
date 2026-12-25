# One VPN — Claude Code Project Context

@HANDOFF.md

## Working Agreement

- Read `HANDOFF.md` above before making changes.
- Always run `python3 tools/check_guardrails.py` and `python3 tools/build_routing_lists.py --check` before every commit/push.
- Never commit secrets, signing certificates (`.p8`, `.p12`, `.jks`), provisioning profiles, or Firebase configs.
- Keep `desktop/ui/index.html` and `core/go/pkg/daemon/ui/index.html` byte-identical.
- Keep commits clean and small so other agents and developers can sync directly via Git.
