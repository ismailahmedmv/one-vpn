#!/usr/bin/env python3
"""Send a tested version to the public App Store or Google Play.

Used only by .github/workflows/public-release.yml, after the owner's approval.

  public_release.py apple  --bundle-id app.onevpn --platform IOS --version 1.3.0 [--check]
  public_release.py google --package app.onevpn --version 1.3.0 [--check]

--check reads everything a release needs and changes nothing. Both commands can be run again safely:
a version that is already submitted or released is left alone.

Keys come from the environment and are never printed:
  apple:  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8
  google: PLAY_ACCESS_TOKEN
WHATS_NEW holds the text users see. Only the Python standard library and openssl are used.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

APPLE_HOST = "https://api.appstoreconnect.apple.com"
GOOGLE_HOST = "https://androidpublisher.googleapis.com"
NOTES_LANGUAGE = "en-US"

APPLE_EDITABLE = {
    "PREPARE_FOR_SUBMISSION",
    "DEVELOPER_REJECTED",
    "REJECTED",
    "METADATA_REJECTED",
    "INVALID_BINARY",
}
# Added to a submission that was never sent, for example because an earlier run stopped halfway.
APPLE_ADDED = "READY_FOR_REVIEW"
APPLE_FINISHED = {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}


class ReleaseError(Exception):
    pass


def request(method: str, url: str, token: str, payload: dict | None = None) -> dict:
    data = None if payload is None else json.dumps(payload).encode()
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    call = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(call, timeout=120) as answer:
            body = answer.read()
    except urllib.error.HTTPError as error:
        raise ReleaseError(f"The store answered {error.code}: {describe_error(error.read())}") from None
    except urllib.error.URLError as error:
        raise ReleaseError(f"Could not reach the store: {error.reason}") from None
    return json.loads(body) if body else {}


def describe_error(body: bytes) -> str:
    text = body.decode("utf-8", "replace")
    try:
        answer = json.loads(text)
        if "errors" in answer:
            text = "; ".join(item.get("detail") or item.get("title", "") for item in answer["errors"])
        else:
            text = answer["error"]["message"]
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    return " ".join(text.split())[:800]


# --- Apple -----------------------------------------------------------------------------------------


def base64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der: bytes) -> bytes:
    """Turn openssl's DER signature into the 64 bytes that ES256 tokens use."""

    def read_integer(position: int) -> tuple[bytes, int]:
        if der[position] != 0x02:
            raise ReleaseError("openssl returned an unexpected signature")
        end = position + 2 + der[position + 1]
        return der[position + 2 : end].lstrip(b"\0").rjust(32, b"\0"), end

    r, position = read_integer(2)
    s, _ = read_integer(position)
    return r + s


def apple_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer_id, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}
    message = ".".join(base64url(json.dumps(part).encode()) for part in (header, claims))
    # The file is readable by this user only and is deleted straight away.
    with tempfile.NamedTemporaryFile("w", suffix=".p8") as key_file:
        key_file.write(private_key.strip() + "\n")
        key_file.flush()
        result = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_file.name],
            input=message.encode(),
            capture_output=True,
        )
    if result.returncode != 0:
        raise ReleaseError("ASC_KEY_P8 is not a usable App Store Connect key.")
    return f"{message}.{base64url(raw_signature(result.stdout))}"


class Apple:
    def __init__(self, token: str, platform: str) -> None:
        self.token = token
        self.platform = platform

    def call(self, method: str, path: str, payload: dict | None = None, **query: str) -> dict:
        url = APPLE_HOST + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        return request(method, url, self.token, payload)

    def find(self, path: str, **query: str) -> list[dict]:
        return self.call("GET", path, **query)["data"]


def release_apple(api: Apple, bundle_id: str, version: str, notes: str, check: bool) -> str:
    label = f"{bundle_id} {version}"
    apps = [
        app
        for app in api.find("/v1/apps", **{"filter[bundleId]": bundle_id})
        if app["attributes"]["bundleId"] == bundle_id
    ]
    if not apps:
        raise ReleaseError(f"App Store Connect has no app with the bundle ID {bundle_id}.")
    app = {"type": "apps", "id": apps[0]["id"]}

    versions = api.find(
        f"/v1/apps/{app['id']}/appStoreVersions", **{"filter[platform]": api.platform, "limit": "50"}
    )
    released = any(item["attributes"]["appVersionState"] in APPLE_FINISHED for item in versions)
    ours = next((item for item in versions if item["attributes"]["versionString"] == version), None)
    state = ours["attributes"]["appVersionState"] if ours else None
    if state and state not in APPLE_EDITABLE and state != APPLE_ADDED:
        return f"{label} was already sent to Apple (state: {state}). Nothing to do."

    others = [item for item in versions if item is not ours]
    for item in others:
        other_state = item["attributes"]["appVersionState"]
        if other_state not in APPLE_EDITABLE | APPLE_FINISHED:
            raise ReleaseError(
                f"Version {item['attributes']['versionString']} is still with Apple (state: {other_state}). "
                "Finish or cancel it in App Store Connect first."
            )
    if released and not notes:
        raise ReleaseError("An update needs a line about what is new.")

    builds = api.find(
        "/v1/builds",
        **{
            "filter[app]": app["id"],
            "filter[preReleaseVersion.version]": version,
            "filter[preReleaseVersion.platform]": api.platform,
            "filter[processingState]": "VALID",
            "filter[expired]": "false",
            "sort": "-uploadedDate",
            "limit": "1",
        },
    )
    if not builds:
        raise ReleaseError(f"TestFlight has no finished build of {label}. Release it to the testers first.")
    build = builds[0]
    if build["attributes"].get("usesNonExemptEncryption") is None:
        raise ReleaseError(f"Apple's encryption question is not answered for this build of {label}.")

    submissions = api.find(
        "/v1/reviewSubmissions",
        **{"filter[app]": app["id"], "filter[platform]": api.platform, "filter[state]": "READY_FOR_REVIEW"},
    )
    if submissions and state != APPLE_ADDED:
        if api.find(f"/v1/reviewSubmissions/{submissions[0]['id']}/items"):
            raise ReleaseError("App Store Connect already has an unsent submission with other items in it.")
    if state == APPLE_ADDED and not submissions:
        raise ReleaseError(f"{label} is marked ready for review, but its submission was not found.")

    summary = f"{label}, build {build['attributes']['version']}"
    if check:
        return f"{summary} is ready to send to App Store review."

    if state != APPLE_ADDED:
        target = ours or next(
            (item for item in others if item["attributes"]["appVersionState"] in APPLE_EDITABLE), None
        )
        # AFTER_APPROVAL puts the version on sale by itself once Apple approves it.
        attributes = {"versionString": version, "releaseType": "AFTER_APPROVAL"}
        relationships = {"build": {"data": {"type": "builds", "id": build["id"]}}}
        if target:
            payload = {"type": "appStoreVersions", "id": target["id"], "attributes": attributes}
            payload["relationships"] = relationships
            api.call("PATCH", f"/v1/appStoreVersions/{target['id']}", {"data": payload})
        else:
            attributes["platform"] = api.platform
            relationships["app"] = {"data": app}
            payload = {"type": "appStoreVersions", "attributes": attributes, "relationships": relationships}
            target = api.call("POST", "/v1/appStoreVersions", {"data": payload})["data"]

        if released:
            for item in api.find(f"/v1/appStoreVersions/{target['id']}/appStoreVersionLocalizations"):
                change = {"type": item["type"], "id": item["id"], "attributes": {"whatsNew": notes}}
                api.call("PATCH", f"/v1/appStoreVersionLocalizations/{item['id']}", {"data": change})

        if not submissions:
            payload = {
                "type": "reviewSubmissions",
                "attributes": {"platform": api.platform},
                "relationships": {"app": {"data": app}},
            }
            submissions = [api.call("POST", "/v1/reviewSubmissions", {"data": payload})["data"]]
        payload = {
            "type": "reviewSubmissionItems",
            "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submissions[0]["id"]}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": target["id"]}},
            },
        }
        api.call("POST", "/v1/reviewSubmissionItems", {"data": payload})

    submission = submissions[0]["id"]
    payload = {"type": "reviewSubmissions", "id": submission, "attributes": {"submitted": True}}
    api.call("PATCH", f"/v1/reviewSubmissions/{submission}", {"data": payload})
    return f"{summary} was sent to App Store review. It goes on sale by itself once Apple approves it."


# --- Google ----------------------------------------------------------------------------------------


def release_google(token: str, package: str, version: str, notes: str, check: bool) -> str:
    edits = f"{GOOGLE_HOST}/androidpublisher/v3/applications/{package}/edits"
    edit = f"{edits}/{request('POST', edits, token, {})['id']}"
    committed = False
    try:
        tracks = {
            track["track"]: track.get("releases", [])
            for track in request("GET", f"{edit}/tracks", token).get("tracks", [])
        }
        tested = [item for item in tracks.get("internal", []) if item.get("status") == "completed"]
        codes = [int(code) for item in tested for code in item.get("versionCodes", [])]
        if not codes:
            raise ReleaseError("Google Play internal testing has no finished release.")
        code = max(codes)
        name = next(item.get("name", "") for item in tested if str(code) in item["versionCodes"])
        # Google Play names a release after its version, such as "104 (1.3.0)".
        if not re.search(rf"(?<![\d.]){re.escape(version)}(?![\d.])", name):
            raise ReleaseError(
                f"The newest internal testing release is {name or code}, not {version}. "
                "Release the version to the testers first."
            )

        summary = f"{package} {version}, build {code}"
        for item in tracks.get("production", []):
            if str(code) in item.get("versionCodes", []):
                return f"{summary} is already on the public track (state: {item.get('status')}). Nothing to do."
        if check:
            return f"{summary} is ready to go public on Google Play."

        release = {"status": "completed", "versionCodes": [str(code)]}
        if notes:
            release["releaseNotes"] = [{"language": NOTES_LANGUAGE, "text": notes}]
        request("PUT", f"{edit}/tracks/production", token, {"track": "production", "releases": [release]})
        # Nothing changes on Google Play before this call. Stop rather than cancel a review under way.
        request("POST", f"{edit}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW", token)
        committed = True
        return f"{summary} was sent to the public Google Play track. Google may review it first."
    finally:
        if not committed:
            try:
                request("DELETE", edit, token)
            except ReleaseError as error:
                print(f"::warning::Could not delete the unused Google Play edit. {error}")


def secret(name: str) -> str:
    value = os.environ.get(name, "")
    if not value.strip():
        raise ReleaseError(f"The secret or token {name} is missing.")
    return value


def main() -> int:
    parser = argparse.ArgumentParser(description="Send a tested version to a public store.")
    stores = parser.add_subparsers(dest="store", required=True)
    apple = stores.add_parser("apple")
    apple.add_argument("--bundle-id", required=True)
    apple.add_argument("--platform", choices=["IOS", "MAC_OS"], required=True)
    google = stores.add_parser("google")
    google.add_argument("--package", required=True)
    for store in (apple, google):
        store.add_argument("--version", required=True)
        store.add_argument("--check", action="store_true", help="Read only: change nothing")
    args = parser.parse_args()
    notes = os.environ.get("WHATS_NEW", "").strip()

    try:
        if args.store == "apple":
            token = apple_token(secret("ASC_KEY_ID"), secret("ASC_ISSUER_ID"), secret("ASC_KEY_P8"))
            api = Apple(token, args.platform)
            message = release_apple(api, args.bundle_id, args.version, notes, args.check)
        else:
            token = secret("PLAY_ACCESS_TOKEN")
            message = release_google(token, args.package, args.version, notes, args.check)
    except ReleaseError as error:
        print(f"::error::{error}")
        return 1
    print(message)
    summary_file = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_file:
        with open(summary_file, "a", encoding="utf-8") as handle:
            handle.write(f"- {message}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
