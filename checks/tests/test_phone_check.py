import sys
import unittest
from datetime import date
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import phone_check  # noqa: E402

BOUNDS = "[0,0][10,10]"


class FakePhone:
    """A phone whose app follows the taps. Addresses are the ones other apps show in each mode."""

    def __init__(self, addresses=None, terms_accepted=True, mode="off", crash="", summary="All apps protected",
                 warp=None, error=None, curl=True):
        self.addresses = addresses or {"off": "real", "dns": "real", "fast": "hidden", "private": "hidden"}
        self.ipv6 = {}
        self.warp = warp or {"fast": "on", "private": "on"}
        self.terms_accepted, self.mode, self.crash, self.summary = terms_accepted, mode, crash, summary
        self.error, self.curl = error, curl
        self.dialog = False
        self.tapped = []

    def shell(self, command):
        if command.startswith("pm path"):
            return "package:/data/app/base.apk"
        if command.startswith("logcat"):
            return self.crash
        if command.startswith("command -v curl"):
            return "/system/bin/curl" if self.curl else ""
        return ""

    def screen(self):
        def node(**attributes):
            return {"package": phone_check.APP, "bounds": BOUNDS, **attributes}
        if self.dialog:
            return [node(text=text) for text in ("Cloudflare's terms", "Not now", "Agree and connect")]
        title = {"off": "Not protected", "dns": "Safe DNS on"}.get(self.mode, "Protected · Automatic")
        if self.error and self.mode == "fast":
            title = "Couldn't connect"
        return [node(text=title), node(text=self.error or "hint"), node(text=self.summary)] + [
            node(**{"content-desc": name, "selected": "false", "checked": str(mode == self.mode).lower()})
            for mode, name in phone_check.DOTS.items()
        ]

    def tap(self, node):
        name = node.get("text") or node["content-desc"]
        self.tapped.append(name)
        if name == "Not now":
            self.dialog = False
        for mode, label in phone_check.DOTS.items():
            if name == label:
                if mode in ("fast", "private") and not self.terms_accepted:
                    self.dialog = True
                else:
                    self.mode = mode

    def trace(self, kind):
        address = (self.addresses if kind == "ipv4" else self.ipv6).get(self.mode)
        return {"ip": address, "warp": self.warp.get(self.mode, "off")} if address else {}

    def online(self):
        return bool(self.addresses.get(self.mode))

    def finds_names(self):
        return True


def check(phone, modes=tuple(phone_check.DOTS)):
    with mock.patch.object(phone_check, "Android", lambda device: phone), mock.patch.object(phone_check.time, "sleep"):
        results = phone_check.check_android(None, list(modes))
    return {name: (state, detail) for name, state, detail in results}, phone_check.summary(results)


class AndroidModes(unittest.TestCase):
    def test_a_healthy_phone_passes_and_shows_no_address(self):
        phone = FakePhone(mode="dns")
        _, (text, code) = check(phone)
        self.assertEqual(code, 0, text)
        self.assertNotIn("real\n", text)
        self.assertNotIn("hidden\n", text)
        self.assertEqual(phone.mode, "dns")  # back as it was

    def test_a_leak_fails(self):
        for name, phone in (("IPv4", FakePhone({"off": "real", "fast": "real"})), ("IPv6", FakePhone())):
            if name == "IPv6":
                phone.ipv6 = {"off": "real6", "fast": "real6"}
            results, (_, code) = check(phone, ["off", "fast"])
            self.assertEqual(code, 1)
            self.assertIn(f"LEAK: other apps still show the real {name}", results["Fast"][1])

    def test_no_internet_and_errors_fail(self):
        results, _ = check(FakePhone({"off": "real"}), ["off", "fast"])
        self.assertEqual(results["Fast"], (phone_check.FAILED, "other apps have no internet"))
        results, _ = check(FakePhone(error="No route"), ["off", "fast"])
        self.assertEqual(results["Fast"], (phone_check.FAILED, 'the app says "Couldn\'t connect": No route'))

    def test_never_agrees_to_the_terms(self):
        phone = FakePhone(terms_accepted=False)
        results, (_, code) = check(phone)
        self.assertEqual(code, 3)
        self.assertEqual(results["Fast"][0], phone_check.NOT_TESTED)
        self.assertNotIn("Agree and connect", phone.tapped)

    def test_what_it_can_not_see_is_not_a_pass(self):
        for phone in (FakePhone(curl=False), FakePhone(summary="Only 2 apps protected")):
            results, (_, code) = check(phone, ["off", "fast"])
            self.assertEqual((code, results["Fast"][0]), (3, phone_check.NOT_TESTED))

    def test_a_crash_fails(self):
        crash = f"FATAL EXCEPTION: main\nProcess: {phone_check.APP}, PID: 1\njava.lang.IllegalStateException: x"
        results, (_, code) = check(FakePhone(crash=crash), ["off"])
        self.assertEqual(code, 1)
        self.assertIn("IllegalStateException", results["No crash"][1])
        self.assertEqual(check(FakePhone(crash="Process: com.other, PID: 1\nx"), ["off"])[1][1], 0)


class IPhone(unittest.TestCase):
    connected = {"state": "connected", "mode": "full-tunnel", "profile": "full-speed"}

    def judge(self, status, processes="OneVPN\nOneVPNTunnel", logs="", expect="fast"):
        results = phone_check.judge_iphone(status, processes, logs, expect, date(2026, 12, 29))
        return results[0][1], phone_check.summary(results)[1]

    def test_connected_is_still_incomplete_without_the_leak_check(self):
        self.assertEqual(self.judge(self.connected), (phone_check.PASSED, 3))

    def test_a_wrong_mode_an_error_and_a_stopped_tunnel_fail(self):
        self.assertEqual(self.judge(self.connected, expect="private")[1], 1)
        self.assertEqual(self.judge({**self.connected, "state": "error", "lastError": "x"})[1], 1)
        self.assertEqual(self.judge(self.connected, processes="OneVPN")[1], 1)

    def test_only_new_crashes_fail(self):
        self.assertEqual(self.judge({}, "", "OneVPNTunnel-2026-12-28-101010.ips", "off")[1], 1)
        self.assertEqual(self.judge({}, "", "OneVPNTunnel-2026-11-01-101010.ips", "off")[1], 0)


if __name__ == "__main__":
    unittest.main()
