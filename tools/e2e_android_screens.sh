#!/usr/bin/env bash
# Runs ScreenTest and then random taps on a running emulator, using already built
# debug APKs without the Cloudflare engine. SEED repeats a failed random run.
set -euo pipefail

PKG=app.onevpn
APK=android/app/build/outputs/apk/debug/app-debug.apk
TEST_APK=android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
SHOTS=/data/local/tmp/onevpn-screens
SEED="${SEED:-$RANDOM}"
status=0

# Registering a device accepts Cloudflare's terms, so the code that does it must not be there.
if unzip -l "$APK" | grep -qiE "libgojni|libonevpn_tor"; then
  echo "::error::Build the APK without the Cloudflare and Tor engines for these tests"
  exit 1
fi

adb install -r "$APK"
adb install -r "$TEST_APK"
adb shell "rm -rf $SHOTS && mkdir -p $SHOTS"
# No internet at all: a second guard, and the same screens on every run.
adb shell svc wifi disable
adb shell svc data disable

adb logcat -c
timeout 1800 adb shell am instrument -w -e class "$PKG.ScreenTest" \
  "$PKG.test/androidx.test.runner.AndroidJUnitRunner" | tee /tmp/screen_test.txt || true
if ! grep -qE "^OK \([0-9]+ tests\)" /tmp/screen_test.txt; then
  echo "::error::Android screen tests failed"
  adb logcat -d -s AndroidRuntime TestRunner | tail -100
  status=1
fi

# Fast, Private and Safe DNS may be tapped too, so give the VPN permission first.
adb shell pm clear "$PKG"
adb shell appops set "$PKG" ACTIVATE_VPN allow
adb logcat -c
echo "Random taps: SEED=$SEED"
if ! timeout 900 adb shell monkey -p "$PKG" -s "$SEED" --throttle 40 --pct-syskeys 0 --pct-appswitch 2 \
  -v 8000 > /tmp/monkey.txt 2>&1 || ! grep -q "Monkey finished" /tmp/monkey.txt; then
  echo "::error::Random taps broke the app. Repeat with SEED=$SEED"
  grep -vE "^ *:Sending" /tmp/monkey.txt | tail -80
  adb shell screencap -p "$SHOTS/random-taps-failed.png" || true
  status=1
fi

adb pull "$SHOTS" onevpn-android-screens || true
exit "$status"
