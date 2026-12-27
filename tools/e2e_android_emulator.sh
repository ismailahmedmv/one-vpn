#!/usr/bin/env bash
set -euo pipefail

adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb logcat -c
adb shell am start -W -n app.onevpn/.MainActivity
sleep 5

PID="$(adb shell pidof app.onevpn | tr -d '\r')"
if [ -z "$PID" ]; then
  echo "::error::app.onevpn crashed or exited on launch"
  adb logcat -d -t 200
  exit 1
fi
echo "app.onevpn running with PID=$PID"

adb shell uiautomator dump /sdcard/onevpn_ui.xml
adb pull /sdcard/onevpn_ui.xml /tmp/onevpn_ui.xml
for label in Off "Safe DNS" Fast Private; do
  if ! grep -q "$label" /tmp/onevpn_ui.xml; then
    echo "::error::Missing 4-state switch label: $label"
    cat /tmp/onevpn_ui.xml
    exit 1
  fi
done
echo "All 4-state switch labels verified on Android emulator."

adb shell screencap -p /sdcard/onevpn_home.png
adb pull /sdcard/onevpn_home.png onevpn_android_emulator_home.png
