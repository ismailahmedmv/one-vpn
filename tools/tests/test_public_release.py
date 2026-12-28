"""Tests for public_release.py against small stand-ins for the App Store Connect and Google Play APIs."""

import base64
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import public_release as pr  # noqa: E402


class FakeApple:
    """Keeps just enough App Store Connect state for one app."""

    def __init__(self, versions=(), builds=("7",), submission=None, encryption=False):
        self.versions = [
            {"type": "appStoreVersions", "id": f"v{n}", "attributes": {"versionString": v, "appVersionState": s}}
            for n, (v, s) in enumerate(versions)
        ]
        self.builds = [
            {"type": "builds", "id": f"b{b}", "attributes": {"version": b, "usesNonExemptEncryption": encryption}}
            for b in builds
        ]
        self.submission = submission  # None, or the list of items in the unsent submission
        self.writes = []

    def __call__(self, method, url, token, payload=None):
        path = url.removeprefix(pr.APPLE_HOST).split("?")[0]
        if method != "GET":
            self.writes.append((method, path, payload["data"]))
            return {"data": {**payload["data"], "id": payload["data"].get("id", "new")}}
        if path == "/v1/apps":
            return {"data": [{"id": "app", "attributes": {"bundleId": "app.onevpn"}}]}
        if path == "/v1/apps/app/appStoreVersions":
            return {"data": self.versions}
        if path == "/v1/builds":
            return {"data": self.builds}
        if path == "/v1/reviewSubmissions":
            return {"data": [] if self.submission is None else [{"id": "sub"}]}
        if path == "/v1/reviewSubmissions/sub/items":
            return {"data": self.submission}
        if path.endswith("/appStoreVersionLocalizations"):
            return {"data": [{"type": "appStoreVersionLocalizations", "id": "en"}]}
        raise AssertionError(f"unexpected call {method} {path}")


class AppleTest(unittest.TestCase):
    def release(self, fake, check=False, notes="Faster"):
        with mock.patch.object(pr, "request", fake):
            return pr.release_apple(pr.Apple("token", "IOS"), "app.onevpn", "1.3.0", notes, check)

    def test_update_is_created_and_submitted(self):
        fake = FakeApple([("1.2.0", "READY_FOR_DISTRIBUTION")])
        self.release(fake)
        self.assertEqual(
            [(method, path) for method, path, _ in fake.writes],
            [
                ("POST", "/v1/appStoreVersions"),
                ("PATCH", "/v1/appStoreVersionLocalizations/en"),
                ("POST", "/v1/reviewSubmissions"),
                ("POST", "/v1/reviewSubmissionItems"),
                ("PATCH", "/v1/reviewSubmissions/new"),
            ],
        )
        created = fake.writes[0][2]
        self.assertEqual(created["attributes"]["releaseType"], "AFTER_APPROVAL")
        self.assertEqual(created["relationships"]["build"]["data"]["id"], "b7")
        self.assertEqual(fake.writes[-1][2]["attributes"], {"submitted": True})

    def test_first_release_reuses_the_prepared_version_without_whats_new(self):
        fake = FakeApple([("1.0", "PREPARE_FOR_SUBMISSION")])
        self.release(fake)
        self.assertEqual(fake.writes[0][:2], ("PATCH", "/v1/appStoreVersions/v0"))
        self.assertEqual(fake.writes[0][2]["attributes"]["versionString"], "1.3.0")
        self.assertFalse([path for _, path, _ in fake.writes if "Localizations" in path])

    def test_check_changes_nothing(self):
        fake = FakeApple([("1.2.0", "READY_FOR_DISTRIBUTION")])
        self.assertIn("ready", self.release(fake, check=True))
        self.assertEqual(fake.writes, [])

    def test_running_again_after_submitting_changes_nothing(self):
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_DISTRIBUTION"):
            fake = FakeApple([("1.3.0", state)])
            self.assertIn("Nothing to do", self.release(fake))
            self.assertEqual(fake.writes, [])

    def test_running_again_after_stopping_halfway_only_submits(self):
        fake = FakeApple([("1.3.0", "READY_FOR_REVIEW")], submission=[{"id": "item"}])
        self.release(fake)
        self.assertEqual([path for _, path, _ in fake.writes], ["/v1/reviewSubmissions/sub"])

    def test_problems_stop_before_any_change(self):
        live = ("1.2.0", "READY_FOR_DISTRIBUTION")
        cases = {
            "no build": (FakeApple([live], builds=()), "Faster"),
            "encryption question open": (FakeApple([live], encryption=None), "Faster"),
            "other version in review": (FakeApple([("1.2.5", "IN_REVIEW"), live]), "Faster"),
            "foreign submission": (FakeApple([live], submission=[{"id": "x"}]), "Faster"),
            "no notes": (FakeApple([live]), ""),
        }
        for name, (fake, notes) in cases.items():
            with self.subTest(name), self.assertRaises(pr.ReleaseError):
                self.release(fake, notes=notes)
            self.assertEqual(fake.writes, [], name)

    def test_token_signature_is_valid(self):
        key = subprocess.run(
            ["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256"],
            capture_output=True, text=True, check=True,
        ).stdout
        # Several rounds, because r and s vary in length.
        for _ in range(20):
            message, _, signature = pr.apple_token("KEY", "ISSUER", key).rpartition(".")
            raw = base64.urlsafe_b64decode(signature + "==")
            self.assertEqual(len(raw), 64)
            self.verify(key, message, raw)
        claims = json.loads(base64.urlsafe_b64decode(message.split(".")[1] + "=="))
        self.assertLessEqual(claims["exp"] - claims["iat"], 1200)

    def verify(self, key, message, raw):
        def integer(part):
            part = part.lstrip(b"\0") or b"\0"
            part = b"\0" + part if part[0] & 0x80 else part
            return b"\x02" + bytes([len(part)]) + part

        body = integer(raw[:32]) + integer(raw[32:])
        with tempfile.TemporaryDirectory() as tmp:
            for name, data in (("key", key.encode()), ("sig", b"\x30" + bytes([len(body)]) + body)):
                Path(tmp, name).write_bytes(data)
            subprocess.run(
                ["openssl", "dgst", "-sha256", "-prverify", f"{tmp}/key", "-signature", f"{tmp}/sig"],
                input=message.encode(), capture_output=True, check=True,
            )

    def test_bad_key_does_not_leak(self):
        with self.assertRaises(pr.ReleaseError) as caught:
            pr.apple_token("KEY", "ISSUER", "very secret text")
        self.assertNotIn("very secret", str(caught.exception))


class FakeGoogle:
    def __init__(self, internal, production=()):
        self.tracks = [{"track": "internal", "releases": list(internal)},
                       {"track": "production", "releases": list(production)}]
        self.calls = []

    def __call__(self, method, url, token, payload=None):
        path = url.split("/app.onevpn/")[1]
        self.calls.append((method, path, payload))
        if (method, path) == ("POST", "edits"):
            return {"id": "e1"}
        if method == "GET":
            return {"tracks": self.tracks}
        return {}

    def paths(self):
        return [(method, path) for method, path, _ in self.calls]


def google_release(name, code, status="completed"):
    return {"name": name, "status": status, "versionCodes": [str(code)]}


class GoogleTest(unittest.TestCase):
    commit = ("POST", "edits/e1:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW")
    delete = ("DELETE", "edits/e1")

    def release(self, fake, check=False):
        with mock.patch.object(pr, "request", fake):
            return pr.release_google("token", "app.onevpn", "1.3.0", "Faster", check)

    def test_tested_build_goes_to_production(self):
        fake = FakeGoogle([google_release("104 (1.3.0)", 104)], [google_release("90 (1.2.0)", 90)])
        self.release(fake)
        payload = next(payload for method, _, payload in fake.calls if method == "PUT")
        self.assertEqual(payload["track"], "production")
        self.assertEqual(payload["releases"][0]["versionCodes"], ["104"])
        self.assertEqual(payload["releases"][0]["releaseNotes"][0]["text"], "Faster")
        self.assertEqual(fake.paths()[-1], self.commit)

    def test_check_changes_nothing(self):
        fake = FakeGoogle([google_release("104 (1.3.0)", 104)])
        self.assertIn("ready", self.release(fake, check=True))
        self.assertEqual(fake.paths(), [("POST", "edits"), ("GET", "edits/e1/tracks"), self.delete])

    def test_wrong_or_missing_test_build_stops(self):
        for internal in (
            [],
            [google_release("104 (1.3.0)", 104, "draft")],
            [google_release("103 (1.2.0)", 103)],
            [google_release("104 (1.3.01)", 104)],
            [google_release("", 104)],
        ):
            fake = FakeGoogle(internal)
            with self.subTest(internal=internal), self.assertRaises(pr.ReleaseError):
                self.release(fake)
            self.assertNotIn(self.commit, fake.paths())
            self.assertEqual(fake.paths()[-1], self.delete)

    def test_running_again_changes_nothing(self):
        fake = FakeGoogle([google_release("104 (1.3.0)", 104)], [google_release("104 (1.3.0)", 104)])
        self.assertIn("Nothing to do", self.release(fake))
        self.assertNotIn(self.commit, fake.paths())


class WorkflowTest(unittest.TestCase):
    def test_public_stores_are_only_reached_behind_the_owner_approval(self):
        root = Path(__file__).resolve().parents[2]
        for path in (root / ".github/workflows").glob("*.yml"):
            text = path.read_text()
            if path.name == "public-release.yml":
                before, publish = text.split("\n  publish:\n")
                self.assertIn("    environment: public-release\n", publish)
                self.assertNotIn("public_release.py", before)
                self.assertNotIn("--draft=false", before)
            else:
                self.assertNotIn("public_release.py", text, path.name)
                self.assertNotIn("--draft=false", text, path.name)


if __name__ == "__main__":
    unittest.main()
