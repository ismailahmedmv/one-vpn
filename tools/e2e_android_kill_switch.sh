#!/usr/bin/env bash
# Runs KillSwitchLeakTest on a running emulator, using already built debug APKs.
set -euo pipefail

APKS=android/app/build/outputs/apk
adb install -r "$APKS/debug/app-debug.apk"
adb install -r "$APKS/androidTest/debug/app-debug-androidTest.apk"
adb logcat -c
adb shell am instrument -w -e killSwitchLeak true -e class app.onevpn.KillSwitchLeakTest \
  app.onevpn.test/androidx.test.runner.AndroidJUnitRunner | tee /tmp/kill_switch_test.txt
if ! grep -q "^OK (3 tests)" /tmp/kill_switch_test.txt; then
  echo "::error::Android kill switch test failed"
  adb logcat -d -s OneVpnService AndroidRuntime TestRunner | tail -200
  exit 1
fi
