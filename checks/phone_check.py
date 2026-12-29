#!/usr/bin/env python3
"""Check One VPN on a phone connected with a cable, and print one line for each check.

  python3 checks/phone_check.py android                    every mode: Off, Safe DNS, Fast, Private
  python3 checks/phone_check.py android --modes off,dns    only some modes
  python3 checks/phone_check.py iphone --expect fast       the mode that is on now, read only

Android: taps through the modes in the installed app, checks what another app on the phone sees of
the internet, and puts the phone back in the mode it was in. The phone must be unlocked.
iPhone: Apple gives no way to tap from outside, so turn on a mode by hand first. Needs a Mac.

It installs nothing and never agrees to Cloudflare's terms or to Android's VPN question: a person
does that once. The phone's IP addresses are compared but never printed.
Exit code: 0 passed, 1 failed, 2 could not check, 3 something was not tested.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ElementTree
from datetime import date, timedelta
from pathlib import Path

APP = "app.onevpn"
DOTS = {"off": "Off", "dns": "Safe DNS", "fast": "Fast", "private": "Private"}
SECONDS_TO_CONNECT = {"off": 20, "dns": 30, "fast": 60, "private": 150}  # Private may start Tor.
TRACE = {
    "ipv4": "https://1.1.1.1/cdn-cgi/trace",
    "ipv6": "https://[2606:4700:4700::1111]/cdn-cgi/trace",
}

PASSED, FAILED, NOT_TESTED = "passed", "FAILED", "NOT TESTED"


class CannotCheck(Exception):
    pass


class NotTested(Exception):
    pass


class Broken(Exception):
    pass


def run(command: list[str], seconds: int = 60) -> str:
    try:
        result = subprocess.run(
            command, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=seconds,
        )
    except FileNotFoundError:
        raise CannotCheck(f"{command[0]} is not installed") from None
    except subprocess.TimeoutExpired:
        raise CannotCheck(f"no answer from the phone within {seconds} seconds") from None
    if result.returncode != 0:
        raise CannotCheck((result.stderr or result.stdout).strip()[-300:] or f"{command[0]} failed")
    return result.stdout


# Android


class Android:
    def __init__(self, device: str | None):
        lines = run(["adb", "devices"]).splitlines()[1:]
        ready = [line.split()[0] for line in lines if line.split()[1:] == ["device"]]
        if device and device not in ready:
            raise CannotCheck("that phone is not connected, or has not allowed this computer")
        if not device and len(ready) != 1:
            raise CannotCheck(f"{len(ready)} Android phones are ready: connect one, or choose with --device")
        self.adb = ["adb", "-s", device or ready[0]]

    def shell(self, command: str) -> str:
        """A failed command on the phone gives its output too, so callers must check what they read."""
        return run([*self.adb, "shell", f"{command}; true"]).replace("\r", "")

    def screen(self) -> list[dict]:
        for _ in range(4):
            # Removed first, so that a failed read can't return the screen of a moment ago.
            text = self.shell(
                "rm -f /data/local/tmp/onevpn.xml; "
                "uiautomator dump /data/local/tmp/onevpn.xml >/dev/null 2>&1; cat /data/local/tmp/onevpn.xml 2>/dev/null"
            )
            try:
                return [node.attrib for node in ElementTree.fromstring(text).iter("node")]
            except ElementTree.ParseError:
                time.sleep(1)
        raise CannotCheck("the phone's screen can't be read")

    def tap(self, node: dict) -> None:
        left, top, right, bottom = map(int, re.findall(r"\d+", node["bounds"]))
        self.shell(f"input tap {(left + right) // 2} {(top + bottom) // 2}")

    def trace(self, kind: str) -> dict[str, str]:
        """What Cloudflare sees of another app on the phone. Empty when it gets no answer."""
        answer = self.shell(f"curl -s -m 10 '{TRACE[kind]}' 2>/dev/null")
        return dict(line.split("=", 1) for line in answer.splitlines() if "=" in line)

    def online(self) -> bool:
        """For phones without curl."""
        ask = r"(printf 'HEAD / HTTP/1.0\r\nHost: 1.1.1.1\r\n\r\n'; sleep 2) | timeout 8 nc -w 5 1.1.1.1 80 2>/dev/null"
        return self.shell(ask).startswith("HTTP/")

    def finds_names(self) -> bool:
        return self.shell("ping -c 1 -W 2 one.one.one.one 2>&1").startswith("PING one.one.one.one (")


def texts(screen: list[dict]) -> list[str]:
    return [node["text"] for node in screen if node.get("text")]


def button(screen: list[dict], label: str) -> dict | None:
    return next((node for node in screen if node.get("text") == label), None)


def dot(screen: list[dict], mode: str) -> dict | None:
    """The mode's place on the switch. Its label next to it can't be tapped."""
    return next((node for node in screen if node.get("content-desc") == DOTS[mode]), None)


def mode_on_screen(screen: list[dict]) -> str | None:
    for mode in DOTS:
        node = dot(screen, mode)
        if node and node.get("checked") == "true":  # Android reports a chosen radio button as checked.
            return mode
    return None


def open_home(phone: Android) -> list[dict]:
    if not phone.shell(f"pm path {APP}").startswith("package:"):
        raise CannotCheck("One VPN is not installed on this phone")
    phone.shell("input keyevent KEYCODE_WAKEUP")
    phone.shell(f"am start -W -n {APP}/.MainActivity")
    for _ in range(10):
        screen = phone.screen()
        if dot(screen, "off"):
            return screen
        home = next((node for node in screen if node.get("content-desc") == "VPN"
                     and node.get("package") == APP), None)
        if home:
            phone.tap(home)
        time.sleep(1)
    raise CannotCheck("One VPN's home screen did not open: unlock the phone and the app, then try again")


def switch_to(phone: Android, mode: str) -> None:
    """Tap a mode and wait until the app says that it is on."""
    screen = open_home(phone)
    if mode_on_screen(screen) != mode:
        phone.tap(dot(screen, mode))
    deadline = time.monotonic() + SECONDS_TO_CONNECT[mode]
    while True:
        time.sleep(1)
        screen = phone.screen()
        shown = texts(screen)
        if "Before you connect" in shown and button(screen, "Continue"):
            phone.tap(button(screen, "Continue"))  # What the modes do. Nothing is agreed to.
        elif "Cloudflare's terms" in shown:
            if button(screen, "Not now"):
                phone.tap(button(screen, "Not now"))
            raise NotTested("Cloudflare's terms are not accepted on this phone, and only a person can do that")
        elif screen and all(node.get("package") == "com.android.vpndialogs" for node in screen):
            phone.shell("input keyevent KEYCODE_BACK")
            raise NotTested("Android asks if One VPN may be a VPN, and only a person can allow that")
        elif "Couldn't connect" in shown or "Internet blocked" in shown:
            title = "Couldn't connect" if "Couldn't connect" in shown else "Internet blocked"
            reason = shown[shown.index(title) + 1:][:1]
            raise Broken(f"the app says \"{title}\"" + (f": {reason[0][:200]}" if reason else ""))
        elif mode_on_screen(screen) == mode:
            ready = {"off": "Not protected", "dns": "Safe DNS on"}.get(mode, "Protected · ")
            if any(text.startswith(ready) for text in shown):
                return
        if time.monotonic() > deadline:
            now = DOTS.get(mode_on_screen(screen), "no mode")
            raise Broken(f"the app did not finish within {SECONDS_TO_CONNECT[mode]} seconds and shows {now}: "
                         + ", ".join(shown)[:200])


def check_mode(phone: Android, mode: str, real: dict[str, str], has_curl: bool) -> str:
    """Check one mode. Off comes first and fills in the real addresses the other modes must hide."""
    switch_to(phone, mode)
    if mode in ("fast", "private"):
        if not has_curl:
            raise NotTested("connected, but this phone has no curl to look for a leak with")
        if any(re.match(r"Only \d+ apps? protected", text) for text in texts(phone.screen())):
            raise NotTested("connected, but only some apps use the VPN, so this check would be outside it")

    seen = {}
    for _ in range(4):  # The first request after a switch can fail.
        seen = phone.trace("ipv4") if has_curl else {}
        if seen.get("ip") or (not has_curl and phone.online()):
            break
        time.sleep(3)
    else:
        raise Broken("other apps have no internet")
    seen6 = phone.trace("ipv6") if has_curl else {}

    if mode == "off":
        real.update({kind: found["ip"] for kind, found in (("ipv4", seen), ("ipv6", seen6)) if found.get("ip")})
    if not phone.finds_names():
        raise Broken("other apps can't look up websites")
    if mode in ("off", "dns"):
        if seen.get("warp", "off") != "off":
            raise Broken("the traffic goes through Cloudflare's network, but should not")
        return "internet and website lookups work"

    if "ipv4" not in real:
        raise NotTested("connected, but the real address is unknown, so a leak can't be seen")
    for kind, found in (("ipv4", seen), ("ipv6", seen6)):
        if found.get("ip") and found["ip"] == real.get(kind):
            raise Broken(f"LEAK: other apps still show the real {kind.replace('ip', 'IP')} address")
    return f"internet works and the real address is hidden (warp={seen.get('warp', 'unknown')})"


def crashes_since(phone: Android, start: str) -> list[str]:
    lines = phone.shell(f"logcat -b crash -d -v raw -T '{start}'").splitlines()
    found = []
    for index, line in enumerate(lines):
        if re.search(rf"Process: {re.escape(APP)}\b|>>> {re.escape(APP)}\b", line):
            found.append(" ".join(lines[index:index + 2])[:300])
    return found


def check_android(device: str | None, modes: list[str]) -> list[tuple[str, str, str]]:
    phone = Android(device)
    start = phone.shell("date '+%m-%d %H:%M:%S.000'").strip()
    before = mode_on_screen(open_home(phone))
    if not before:  # Without it the phone could not be put back as it was.
        raise CannotCheck("the app does not show which mode is on")
    has_curl = "curl" in phone.shell("command -v curl")
    results = []
    real: dict[str, str] = {}
    try:
        for mode in modes:
            try:
                results.append((DOTS[mode], PASSED, check_mode(phone, mode, real, has_curl)))
            except NotTested as reason:
                results.append((DOTS[mode], NOT_TESTED, str(reason)))
            except Broken as reason:
                results.append((DOTS[mode], FAILED, str(reason)))
    finally:
        try:
            switch_to(phone, before)
        except (NotTested, Broken, CannotCheck) as reason:
            results.append((f"Back to {DOTS[before]}, as it was", FAILED, str(reason)))
    crashes = crashes_since(phone, start)
    results.append(("No crash", FAILED if crashes else PASSED, "; ".join(crashes)))
    return results


# iPhone


def choose_iphone(listing: dict, device: str | None) -> str:
    phones = [
        found["identifier"] for found in listing["result"]["devices"]
        if found.get("hardwareProperties", {}).get("platform") in ("iOS", "iPadOS")
    ]
    if device:
        return device
    if len(phones) != 1:
        raise CannotCheck(f"{len(phones)} iPhones or iPads are paired: choose with --device")
    return phones[0]


def judge_iphone(status: dict, processes: str, crash_logs: str, expect: str, today: date) -> list[tuple[str, str, str]]:
    results = []
    running = "OneVPNTunnel" in processes
    state = status.get("state")
    if expect == "off":
        wrong = running and state == "connected"
        results.append(("Off", FAILED if wrong else PASSED, "the tunnel is still running" if wrong else ""))
    else:
        full_mask = "mask" in (status.get("profile") or "").lower()
        dns_only = "dns" in (status.get("mode") or "").lower()
        now = "dns" if dns_only else "private" if full_mask else "fast"
        if not running:
            result = (FAILED, "the tunnel is not running")
        elif state != "connected":
            result = (FAILED, f"the tunnel says \"{state}\"" + (f": {status['lastError']}" if status.get("lastError") else ""))
        elif now != expect:
            result = (FAILED, f"the phone is in {DOTS[now]}")
        else:
            result = (PASSED, "the tunnel runs and says it is connected")
        results.append((DOTS[expect], *result))
        results.append(("Leaks", NOT_TESTED, "tap Settings, Verify Connection in the app"))

    days = {(today - timedelta(days=back)).isoformat() for back in (0, 1)}
    names = sorted(set(re.findall(r"OneVPN\w*-(\d{4}-\d\d-\d\d)[\w.-]*", crash_logs)) & days)
    results.append(("No crash since yesterday", FAILED if names else PASSED,
                    f"crash reports from {', '.join(names)}" if names else ""))
    return results


def check_iphone(device: str | None, expect: str) -> list[tuple[str, str, str]]:
    control = ["xcrun", "devicectl"]
    with tempfile.TemporaryDirectory() as folder:
        listing = Path(folder) / "devices.json"
        run([*control, "list", "devices", "--json-output", str(listing)])
        phone = ["--device", choose_iphone(json.loads(listing.read_text()), device)]
        processes = run([*control, "device", "info", "processes", *phone])
        crash_logs = run([*control, "device", "info", "files", *phone, "--domain-type", "systemCrashLogs"])
        copy = Path(folder) / "tunnel-status.json"
        status = {}
        try:
            run([*control, "device", "copy", "from", *phone, "--domain-type", "appGroupDataContainer",
                 "--domain-identifier", "group.app.onevpn", "--source", "Library/Caches/tunnel-status.json",
                 "--destination", str(copy)])
            status = json.loads(copy.read_text())
        except CannotCheck:
            if expect != "off":  # The file appears with the first connection.
                raise
        return judge_iphone(status, processes, crash_logs, expect, date.today())


def summary(results: list[tuple[str, str, str]]) -> tuple[str, int]:
    states = [state for _, state, _ in results]
    if FAILED in states:
        verdict, code = "FAILED", 1
    elif NOT_TESTED in states:
        verdict, code = "INCOMPLETE", 3
    else:
        verdict, code = "PASSED", 0
    lines = [f"- {name}: {state}" + (f", {detail}" if detail else "") for name, state, detail in results]
    return "\n".join([verdict, *lines]), code


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    phones = parser.add_subparsers(dest="phone", required=True)
    android = phones.add_parser("android")
    android.add_argument("--modes", default=",".join(DOTS), help="any of off,dns,fast,private")
    iphone = phones.add_parser("iphone")
    iphone.add_argument("--expect", choices=DOTS, required=True, help="the mode that is on now")
    for phone in (android, iphone):
        phone.add_argument("--device", help="which phone, when several are connected")
    options = parser.parse_args()
    try:
        if options.phone == "android":
            chosen = options.modes.split(",")
            if not set(chosen) <= set(DOTS):
                parser.error("--modes needs any of off,dns,fast,private")
            # Off always runs first: it shows the address that the other modes must hide.
            results = check_android(options.device, [mode for mode in DOTS if mode == "off" or mode in chosen])
        else:
            results = check_iphone(options.device, options.expect)
    except CannotCheck as problem:
        print(f"COULD NOT CHECK: {problem}", file=sys.stderr)
        return 2
    text, code = summary(results)
    print(text)
    return code


if __name__ == "__main__":
    sys.exit(main())
