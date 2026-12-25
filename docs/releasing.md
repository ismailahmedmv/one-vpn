# Releasing One VPN

Both iOS (TestFlight) and Android (GitHub Releases with signed APK + Play-ready AAB) build and sign on standard free GitHub Actions runners (`macos-26` and `ubuntu-latest`).

## Quick Commands

```bash
# Check recent iOS/Android release runs and published GitHub Releases
./tools/release.sh status

# Ship a new version across iOS + Android (bumps all targets, commits, pushes, dispatches CI)
./tools/release.sh all --bump 1.0.1 --watch

# Ship only iOS TestFlight
./tools/release.sh ios --bump 1.0.1 --watch

# Ship only Android (signed APK + AAB + SHA256SUMS.txt on GitHub Releases)
./tools/release.sh android --tag v1.0.1-beta.1 --bump 1.0.1 --watch

# Preview a version bump without editing files
python3 tools/bump_version.py --version 1.0.1 --dry-run
```

## What `tools/bump_version.py` Updates

| Target | File | Fields |
|---|---|---|
| iOS | `ios/project.yml` | `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` |
| Android | `android/app/build.gradle.kts` | `versionName`, `versionCode` |
| macOS | `macos/OneVPNMac.xcodeproj/project.pbxproj` | `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` |
| Browser Extension | `extensions/browser/manifest.json` | `version` |

When `--build` is omitted, the build number automatically increments `android/app/build.gradle.kts`'s `versionCode` by `1`.

## Required GitHub Actions Secrets

Configure these under **Settings → Secrets and variables → Actions**:

| Platform | Secret Name | Purpose |
|---|---|---|
| iOS | `APPLE_TEAM_ID` | Apple Developer Team ID |
| iOS | `APP_STORE_CONNECT_KEY_ID` | App Store Connect API Key ID (Admin role for cloud-managed signing) |
| iOS | `APP_STORE_CONNECT_ISSUER_ID` | App Store Connect Issuer ID |
| iOS | `APP_STORE_CONNECT_PRIVATE_KEY` | Contents of `AuthKey_<KEY_ID>.p8` |
| Android | `ANDROID_KEYSTORE_BASE64` | Base64-encoded PKCS12/JKS release keystore |
| Android | `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| Android | `ANDROID_KEY_ALIAS` | Key alias inside the keystore |
| Android | `ANDROID_KEY_PASSWORD` | Key password |

Optional iOS secrets (`BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`) are only needed if you switch away from Apple Cloud-Managed Distribution signing.

## Android Signing Key Backup

Keep an offline backup of your release keystore and credentials outside the repository (for example in `~/.onevpn-signing/` with `chmod 600` permissions). Never commit `.jks`, `.p12`, `.p8`, or password files to Git.
