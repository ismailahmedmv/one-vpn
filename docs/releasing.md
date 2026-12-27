# Releasing One VPN

One button takes a release from a version number to the testers. Everything runs on GitHub's free machines.

- **Button:** GitHub → Actions → **Release** → **Run workflow**. Choose **Release to testers**. Leave the version empty for the next small update.
- **Command:** `./tools/release.sh testers` (or `./tools/release.sh testers 1.3.0`).

**Rehearsal** is the default choice on the button and `./tools/release.sh rehearse` on the command line. It runs the same tests and builds, but signs, uploads and changes nothing. It also works on a branch: `./tools/release.sh rehearse --branch my-branch`.

## What Happens

1. The version and build number are chosen. The build number is always one above the highest used on any platform.
2. Every platform is tested, and the security scan runs. If anything fails, nothing is released.
3. The new version is committed to `main` as `Release vX.Y.Z (build N)`.
4. iPhone and iPad go to TestFlight. Android goes to Google Play Internal testing.
5. The Android, Windows, Linux and browser files go into a **draft** GitHub Release, which only maintainers can see.

If a step fails for a passing reason, use **Re-run failed jobs** on the same run. If the problem is in the code, fix it and start a new release.

`--only ios`, `--only android` and `--only desktop` limit a release to some platforms. `desktop` means Windows, Linux and the browser extension.

## What Still Needs a Person

| Step | Why | How to remove it |
|---|---|---|
| Approve each TestFlight upload | The `testflight` environment has a required reviewer | Settings → Environments → `testflight` → remove the required reviewer |
| Answer Apple's encryption question for each build | The app does not declare an answer yet | Merge the encryption declaration once the owner has confirmed the answer |
| Publish the draft GitHub Release | It makes the files public | Stays: it is a public release |
| App Store and Google Play production | Public releases need the owner's yes | Not automated yet |
| New store terms, legal forms, keys and passwords | Only the owner can give them | Stays |

## Not Covered

- **Mac app:** built and tested, but not sent to testers. It has no distribution signing yet.
- **Browser stores:** the extension zip is in the draft release. Uploading it to the Chrome, Edge and Firefox stores is not automated.
- **Windows and Linux files are not code-signed**, so Windows can show a warning when they are opened.

## Google Play Upload

`android-release.yml` uploads with the `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` secret. When `.github/workflows/play-testing.yml` is on `main`, the release leaves the upload to that workflow and starts it instead, so the same build is never sent twice.

## Files That Carry the Version

`tools/bump_version.py` updates all of them (preview with `--dry-run`):

| Target | File |
|---|---|
| iOS | `ios/project.yml` |
| Android | `android/app/build.gradle.kts` |
| macOS | `macos/project.yml`, `macos/OneVPNMac.xcodeproj/project.pbxproj` |
| Windows and Linux | `core/go/pkg/daemon/daemon.go` |
| Browser extension | `extensions/browser/manifest.json` |

## Secrets

Only the owner adds these. They are never written to a file in Git or shown in a log.

| Where | Names |
|---|---|
| Environment `testflight` | `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` |
| Repository | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` |

## Android Signing Key Backup

Keep an offline backup of your release keystore and credentials outside the repository (for example in `~/.onevpn-signing/` with `chmod 600` permissions). Never commit `.jks`, `.p12`, `.p8`, or password files to Git.
