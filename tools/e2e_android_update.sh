#!/usr/bin/env bash
# Installs an old version, saves made-up data in it, installs the new version on
# top, and checks that everything is still there. Needs a running emulator.
#
# Usage: tools/e2e_android_update.sh NEW_APK NEW_TEST_APK OLD_APK...
# All APKs must be debug builds signed with the same key.
set -euo pipefail

NEW_APK="$1"
TEST_APK="$2"
shift 2
PKG=app.onevpn

fail() {
  echo "::error::$1"
  adb logcat -d -t 200
  exit 1
}

launch() {
  adb shell am start -W -n "$PKG/.MainActivity"
  sleep 5
  adb shell pidof "$PKG" >/dev/null || fail "$2: $PKG crashed or exited on launch ($1)"
}

pref_file() {
  adb shell "run-as $PKG cat shared_prefs/$1.xml"
}

# One app list (up to 1.0.9) or a list per mode (from 1.1.0).
seed_prefs() {
  local apps_key=excludedAppPackages
  if [ "$1" = "single-list" ]; then apps_key=selectedAppPackages; fi
  cat <<XML
<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<map>
    <string name="appTheme">dark</string>
    <string name="routingProfile">full-mask</string>
    <string name="dnsProvider">quad9-doh</string>
    <string name="splitMode">exclude</string>
    <string name="selectedRouteId">update-test</string>
    <string name="anonymousID">1111 2222 3333 4444</string>
    <string name="customRules">[&quot;example.org&quot;,&quot;10.1.0.0/16&quot;]</string>
    <boolean name="killSwitch" value="false" />
    <boolean name="lanBypass" value="false" />
    <boolean name="blockAds" value="true" />
    <set name="$apps_key">
        <string>com.example.bank</string>
        <string>com.example.tv</string>
    </set>
    <string name="customProfiles">[{&quot;id&quot;:&quot;update-test&quot;,&quot;name&quot;:&quot;Update test profile&quot;,&quot;host&quot;:&quot;hy.example&quot;,&quot;port&quot;:8443,&quot;vpnProtocol&quot;:&quot;hysteria2&quot;,&quot;isFullMaskCapable&quot;:true,&quot;rawConfig&quot;:&quot;hy2://made-up@hy.example:8443#Update&quot;}]</string>
</map>
XML
}

for OLD_APK in "$@"; do
  NAME="$(basename "$OLD_APK" .apk)"
  echo "=== Update from $NAME ==="
  FORMAT=list-per-mode
  if [ "$NAME" = "v1.0.9" ]; then FORMAT=single-list; fi

  adb uninstall "$PKG" >/dev/null 2>&1 || true
  adb install "$OLD_APK"
  seed_prefs "$FORMAT" | adb shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/one_vpn_settings.xml'"

  # On launch the old version itself encrypts the profile with the Android Keystore.
  launch "$NAME" "Old version"
  adb shell am force-stop "$PKG"
  pref_file one_vpn_profile_secrets | grep 'name="update-test"' >/dev/null || fail "$NAME did not encrypt the test profile"
  if pref_file one_vpn_settings | grep 'made-up' >/dev/null; then fail "$NAME left the test profile unencrypted"; fi

  adb install -r "$NEW_APK"
  launch "$NAME" "After the update"
  adb shell uiautomator dump /sdcard/onevpn_update.xml
  adb pull /sdcard/onevpn_update.xml /tmp/onevpn_update.xml
  adb shell screencap -p /sdcard/onevpn_update.png
  adb pull /sdcard/onevpn_update.png "onevpn_after_update_from_$NAME.png"
  for text in "Update test profile" "2 apps skip the VPN"; do
    grep -q "$text" /tmp/onevpn_update.xml || fail "Home screen lost \"$text\" after updating from $NAME"
  done

  adb install -r "$TEST_APK"
  adb shell am instrument -w -e afterUpdate true -e class "$PKG.InstalledUpdateTest" \
    "$PKG.test/androidx.test.runner.AndroidJUnitRunner" | tee /tmp/onevpn_update_test.txt
  grep -q "^OK (1 test)" /tmp/onevpn_update_test.txt || fail "Saved data changed after updating from $NAME"
  echo "Update from $NAME kept every profile, rule and setting."
done
