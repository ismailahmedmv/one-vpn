#!/usr/bin/env bash
# Runs KillSwitchLeakTest on a running emulator, using already built debug APKs.
set -euo pipefail

APKS=android/app/build/outputs/apk
adb install -r "$APKS/debug/app-debug.apk"
adb install -r "$APKS/androidTest/debug/app-debug-androidTest.apk"

# Asks a web server for a page and prints "online" or "offline". The test runs it
# as the shell user. It uses nc because not every Android image has curl.
cat > /tmp/check_online.sh <<'EOF'
answer=$( (printf 'HEAD / HTTP/1.0\r\nHost: 1.1.1.1\r\n\r\n'; sleep 2) | timeout 8 nc -w 5 1.1.1.1 80 2>/dev/null)
case "$answer" in HTTP/*) echo online ;; *) echo offline ;; esac
EOF
adb push /tmp/check_online.sh /data/local/tmp/check_online.sh
online=""
for _ in 1 2 3 4 5 6; do
  online=$(adb shell sh /data/local/tmp/check_online.sh | tr -d '\r')
  [ "$online" = online ] && break
  sleep 5
done
if [ "$online" != online ]; then
  echo "::error::The emulator has no internet, or nc does not work: '$online'"
  adb shell 'which nc timeout; nc --help' || true
  exit 1
fi

adb logcat -c
timeout 900 adb shell am instrument -w -e killSwitchLeak true -e class app.onevpn.KillSwitchLeakTest \
  app.onevpn.test/androidx.test.runner.AndroidJUnitRunner | tee /tmp/kill_switch_test.txt || true
if ! grep -q "^OK (3 tests)" /tmp/kill_switch_test.txt; then
  echo "::error::Android kill switch test failed"
  adb logcat -d -s KillSwitchLeakTest OneVpnService AndroidRuntime TestRunner ActivityTaskManager Vpn GoLog | tail -300
  exit 1
fi
