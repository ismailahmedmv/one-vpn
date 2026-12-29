# Checks Without a Person or an AI Reading Along

Each script ends in a short pass or fail result and shows details only for failures. When you do the same check by hand a second time, add it here.

| Instead of | Run |
|---|---|
| Running the checks before a push one by one | `python3 checks/before_push.py` |
| Opening GitHub runs and reading their logs | `python3 checks/ci_report.py --pr 15`, `--branch main` or `--run 12345` |
| Looking for Mac jobs that never got a machine, and starting them again | `python3 checks/ci_report.py --pr 15 --rerun-dropped` |
| Tapping through the modes on an Android phone, and looking for leaks and crashes | `python3 checks/phone_check.py android` |
| Checking the tunnel and crash reports of an iPhone (on a Mac) | `python3 checks/phone_check.py iphone --expect fast` |

`phone_check.py` interrupts the VPN on an Android phone for a few minutes, so ask the phone's owner first. The Android part runs on an emulator in `android-screens.yml`, in Off and Safe DNS. Fast, Private and the iPhone part have not run on a real phone yet.

These already run on GitHub, so read them with `ci_report.py`: leak and kill switch tests, updates from released versions, and the security scan.

## Not Scripted Yet

- **Leaks on an iPhone:** tap Settings, Verify Connection in the app. Apple gives no way to tap or to use another app from outside.
- **After a release:** the checks at 30 minutes and 24 hours.

## What Stays With a Person or an AI

- Finding the cause of a failure and fixing it.
- Judging a new design.
- The security review before each release.
- The first connection on a new device, because it accepts Cloudflare's terms.

This folder is separate from `tools/` because a change in `tools/` builds every app.
