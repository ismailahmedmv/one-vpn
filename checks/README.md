# Checks Without a Person or an AI Reading Along

Each script ends in a short pass or fail result and shows details only for failures. When you do the same check by hand a second time, add it here.

| Instead of | Run |
|---|---|
| Running the checks before a push one by one | `python3 checks/before_push.py` |
| Opening GitHub runs and reading their logs | `python3 checks/ci_report.py --pr 15`, `--branch main` or `--run 12345` |
| Looking for Mac jobs that never got a machine, and starting them again | `python3 checks/ci_report.py --pr 15 --rerun-dropped` |

These already run on GitHub, so read them with `ci_report.py`: leak and kill switch tests, updates from released versions, and the security scan.

## Not Scripted Yet

- **A phone on a cable:** connect in each mode, check the tunnel and look for crashes, as described in `HANDOFF.md`.
- **After a release:** the checks at 30 minutes and 24 hours.

## What Stays With a Person or an AI

- Finding the cause of a failure and fixing it.
- Judging a new design.
- The security review before each release.
- The first connection on a new device, because it accepts Cloudflare's terms.

This folder is separate from `tools/` because a change in `tools/` builds every app.
