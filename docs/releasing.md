# Releasing One VPN

One button takes a release from a version number to the testers. Everything runs on GitHub's free machines.

- **Button:** GitHub → Actions → **Release** → **Run workflow**. Choose **Release to testers**. Leave the version empty for the next small update.
- **Command:** `./tools/release.sh testers` (or `./tools/release.sh testers 1.3.0`).

**Rehearsal** is the default choice on the button and `./tools/release.sh rehearse` on the command line. It runs the same tests and builds, but signs, uploads and changes nothing. It also works on a branch: `./tools/release.sh rehearse --branch my-branch`.

## What Happens

1. The version and build number are chosen. The build number starts at 1 for each new version (see Build Numbers).
2. Every platform is tested, and the security scan runs. If anything fails, nothing is released.
3. The new version is committed to `main` as `Release vX.Y.Z (build N)`.
4. iPhone and iPad go to TestFlight, and so does the Mac app once it is set up (below). Android goes to Google Play Internal testing.
5. The Android, Windows, Linux and browser files go into a **draft** GitHub Release, which only maintainers can see.

If a Mac job never gets a machine because GitHub is busy, `release-retry.yml` starts it again by itself. If a step fails for another passing reason, use **Re-run failed jobs** on the same run. If the problem is in the code, fix it and start a new release.

`--only ios`, `--only mac`, `--only android` and `--only desktop` limit a release to some platforms. `desktop` means Windows, Linux and the browser extension.

## Public Release

Once the testers are happy with a version, start **Public release** in GitHub Actions, or run:

```bash
./tools/release.sh public 1.3.0 --notes "What is new, in the users' words"
```

1. It checks the version, the draft downloads and their checksums, and shows what will happen.
2. GitHub asks the owner for **one yes**. Nothing has changed until then.
3. After the yes, every chosen store is checked first. Then the build the testers have goes to App Store review and to Google Play, and the downloads become public. Once Apple and Google approve, it goes live by itself.

`--only app-store`, `--only google-play` and `--only downloads` limit it. Running it again is safe: a version that was already sent is left alone.

## Set Up Once

Only the owner can do these, because they need the owner's accounts, keys or legal answers.

| Step | Needed for |
|---|---|
| Settings → Environments → `testflight`: remove the required reviewer | iPhone and Mac test releases that run without a person |
| Confirm Apple's encryption answer. The iPhone app now says "no", and the Mac app says nothing, so Apple asks again for each Mac build | Mac test releases without a person, and public Apple releases |
| App Store Connect: add an app with the bundle ID `app.onevpn.mac`, then set the repository variable `MAC_TESTFLIGHT` to `true` | Mac test releases |
| Settings → Environments: add `public-release`, for `main` only, with yourself as required reviewer. Leave "Prevent self-review" off | Every public release. The workflow refuses to run without it |
| Add the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` to `public-release` | App Store |
| Google: a service account that may release to production, trusted for this repository, `main` and the environment `public-release`. Put its names in the variables `PLAY_IDENTITY_PROVIDER` and `PLAY_SERVICE_ACCOUNT` of `public-release` | Google Play |
| Store pages, screenshots, privacy answers, and Google's VPN declaration with its videos | The first public release in each store |
| Organization accounts. [Apple](https://developer.apple.com/app-store/review/guidelines/#5.4) and [Google](https://support.google.com/googleplay/android-developer/answer/10788890) only accept VPN apps from developers registered as an organization. Apple also asks for a VPN licence in places that require one | Public releases |

The production account for Google Play is separate on purpose: the one that uploads test builds may only release to testers.

## What Always Needs the Owner

- The yes for a public release.
- New store terms, legal forms, keys and passwords.

## Not Covered

- **Browser stores:** the extension zip is in the GitHub Release. Uploading it to the Chrome, Edge and Firefox stores is not automated.
- **Windows and Linux files are not code-signed**, so Windows can show a warning when they are opened.
- **Mac app outside TestFlight and the App Store**, such as a direct download.

## Google Play Upload

The release starts `.github/workflows/play-testing.yml` on `main` and waits for it. That workflow makes its own build, uploads it to Internal testing only, and numbers it by itself (100 plus its run number), so the build number on Google Play differs from the one in the release. Google trusts it without a stored key.

## Build Numbers

People see `1.3.0 (1)`, then `1.3.0 (2)` for another build of the same version, and `1.3.1 (1)` for the next version.

| Where | Number |
|---|---|
| TestFlight and the app on iPhone and iPad | The build number |
| The app on Android and Mac | The build number |
| Google Play (`versionCode`) and TestFlight for Mac (`CFBundleVersion`) | A store number that goes up with every release |

[Google](https://developer.android.com/studio/publish/versioning) and [Apple, for Mac apps](https://developer.apple.com/documentation/xcode/setting-the-next-build-number-for-xcode-cloud-builds) refuse a number that goes down, even for a new version. For iPhone and iPad, Apple allows it to start again.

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
| Repository | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` |

## Android Signing Key Backup

Keep an offline backup of your release keystore and credentials outside the repository (for example in `~/.onevpn-signing/` with `chmod 600` permissions). Never commit `.jks`, `.p12`, `.p8`, or password files to Git.
