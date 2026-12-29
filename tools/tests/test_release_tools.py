"""Tests for the release tools. They work on copies, so the repository is never changed."""

import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import textwrap
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION_FILES = [
    "ios/project.yml",
    "android/app/build.gradle.kts",
    "macos/project.yml",
    "macos/OneVPNMac.xcodeproj/project.pbxproj",
    "core/go/pkg/daemon/daemon.go",
    "extensions/browser/manifest.json",
]


class BumpVersionTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        for rel in [*VERSION_FILES, "tools/bump_version.py"]:
            target = self.repo / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / rel, target)
        self.output = self.repo / "output"
        self.bump("--version", "7.0.0", "--build", "700", check=True)

    def bump(self, *args, check=False):
        self.output.write_text("")
        return subprocess.run(
            [sys.executable, str(self.repo / "tools/bump_version.py"), *args],
            env={**os.environ, "GITHUB_OUTPUT": str(self.output)},
            capture_output=True,
            text=True,
            check=check,
        )

    def snapshot(self):
        return {rel: (self.repo / rel).read_text() for rel in VERSION_FILES}

    def test_every_platform_gets_the_version(self):
        self.bump("--version", "8.1.0", check=True)
        for rel, text in self.snapshot().items():
            self.assertIn("8.1.0", text, rel)
            self.assertNotRegex(text, r"(?<![\d.])7\.0\.0(?![\d.])", rel)
        self.assertEqual(self.output.read_text(), "version=8.1.0\nbuild=1\n")

    def test_empty_version_means_next_small_update(self):
        self.bump("--version", "", check=True)
        self.assertEqual(self.output.read_text(), "version=7.0.1\nbuild=1\n")

    def test_same_version_gets_the_next_build_number(self):
        self.bump("--version", "7.0.0", check=True)
        self.assertEqual(self.output.read_text(), "version=7.0.0\nbuild=701\n")

    def test_build_starts_at_one_while_store_numbers_keep_rising(self):
        store = int(re.search(r"versionCode = (\d+)", self.snapshot()["android/app/build.gradle.kts"])[1])
        path = self.repo / "macos/project.yml"
        path.write_text(path.read_text().replace(f'CURRENT_PROJECT_VERSION: "{store}"', 'CURRENT_PROJECT_VERSION: "900"'))
        self.bump("--version", "7.1.0", check=True)
        files = self.snapshot()

        def numbers(rel, pattern):
            return set(re.findall(pattern, files[rel]))

        self.assertEqual(numbers("ios/project.yml", r'CURRENT_PROJECT_VERSION: "(\d+)"'), {"1"})
        self.assertEqual(numbers("android/app/build.gradle.kts", r"versionCode = (\d+)"), {"901"})
        self.assertEqual(numbers("android/app/build.gradle.kts", r'"BUILD_NUMBER", "(\d+)"'), {"1"})
        self.assertEqual(numbers("macos/project.yml", r'CURRENT_PROJECT_VERSION: "(\d+)"'), {"901"})
        self.assertEqual(numbers("macos/project.yml", r'ONEVPN_BUILD_NUMBER: "(\d+)"'), {"1"})
        project = "macos/OneVPNMac.xcodeproj/project.pbxproj"
        self.assertEqual(numbers(project, r"CURRENT_PROJECT_VERSION = (\d+);"), {"901"})
        self.assertEqual(numbers(project, r"ONEVPN_BUILD_NUMBER = (\d+);"), {"1"})

    def test_bad_requests_change_nothing(self):
        before = self.snapshot()
        for args in (
            ["--version", "6.9.9"],
            ["--version", "1.2"],
            ["--version", "8.0.0\nx=1"],
            ["--version", "7.0.0", "--build", "700"],
            ["--version", "8.0.0", "--build", "0"],
        ):
            with self.subTest(args=args):
                self.assertNotEqual(self.bump(*args).returncode, 0)
                self.assertEqual(self.snapshot(), before)

    def test_dry_run_changes_nothing(self):
        before = self.snapshot()
        self.bump("--version", "8.0.0", "--dry-run", check=True)
        self.assertEqual(self.snapshot(), before)


class PackageReleaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.src = Path(tmp.name) / "in"
        self.out = Path(tmp.name) / "out"
        self.src.mkdir()

    def add(self, *paths):
        for rel in paths:
            path = self.src / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(rel)

    def package(self):
        return subprocess.run(
            ["bash", str(ROOT / "tools/package_release.sh"), "9.9.9", str(self.src), str(self.out)],
            capture_output=True,
            text=True,
        )

    def test_desktop_downloads_include_their_engine(self):
        self.add(
            "onevpn-core-windows/onevpn-core-windows-amd64.exe",
            "onevpn-engine-usque-windows-amd64/usque.exe",
            "onevpn-engine-usque-windows-amd64/usque-LICENSE.txt",
            "onevpn-core-linux/onevpn-core-linux-amd64",
            "onevpn-engine-usque-linux-amd64/usque",
            "onevpn-engine-usque-linux-amd64/usque-LICENSE.txt",
            "one-vpn-browser-extension-mv3/one-vpn-browser-extension-mv3.zip",
        )
        result = self.package()
        self.assertEqual(result.returncode, 0, result.stderr)
        with zipfile.ZipFile(self.out / "OneVPN-v9.9.9-windows-x64.zip") as archive:
            names = archive.namelist()
        self.assertIn("OneVPN-v9.9.9-windows-x64/onevpn-core.exe", names)
        self.assertIn("OneVPN-v9.9.9-windows-x64/engines/usque.exe", names)
        with tarfile.open(self.out / "OneVPN-v9.9.9-linux-x64.tar.gz") as archive:
            for name in ("onevpn-core", "engines/usque"):
                member = archive.getmember(f"OneVPN-v9.9.9-linux-x64/{name}")
                self.assertEqual(member.mode & 0o111, 0o111, name)
        checksums = (self.out / "SHA256SUMS.txt").read_text().splitlines()
        self.assertEqual(len(checksums), 3)

    def test_missing_engine_stops_the_release(self):
        self.add("onevpn-core-windows/onevpn-core-windows-amd64.exe")
        self.assertNotEqual(self.package().returncode, 0)

    def test_android_only_release(self):
        self.add("one-vpn-android-release/OneVPN-v9.9.9-release.apk")
        self.assertEqual(self.package().returncode, 0)
        self.assertEqual(
            sorted(path.name for path in self.out.iterdir()),
            ["OneVPN-v9.9.9-release.apk", "SHA256SUMS.txt"],
        )


class AppleTestMachineTest(unittest.TestCase):
    """Changes are tested on Intel Macs, but no release goes out without the Xcode 27 tests."""

    def machine(self, workflow, called):
        text = (ROOT / ".github/workflows" / workflow).read_text()
        after = text.split(f"uses: ./.github/workflows/{called}\n    with:\n      os: ")
        self.assertEqual(len(after), 2, f"{workflow} should call {called} once")
        return after[1].split("\n")[0]

    def test_releases_need_xcode_27(self):
        for called in ("ios.yml", "macos.yml"):
            self.assertEqual(self.machine("release-all.yml", called), "xcode-27")
            self.assertEqual(self.machine("builds.yml", called), "macos-26-intel")

    def test_the_gate_waits_for_both_apps(self):
        text = (ROOT / ".github/workflows/release-all.yml").read_text()
        gate = text.split("\n  gate:\n")[1].split("needs: [")[1].split("]")[0].split(", ")
        self.assertIn("test-ios", gate)
        self.assertIn("test-macos", gate)

    def test_uploads_only_start_from_the_release(self):
        for name in ("testflight.yml", "testflight-mac.yml"):
            self.assertNotIn("workflow_dispatch:", (ROOT / ".github/workflows" / name).read_text())


class GateTest(unittest.TestCase):
    """Runs the gate's own script from release-all.yml."""

    def gate(self, results, platforms="all"):
        workflow = (ROOT / ".github/workflows/release-all.yml").read_text()
        step = workflow.split("- name: Stop unless every test passed", 1)[1]
        script = step.split("run: |\n", 1)[1].split("\n\n", 1)[0]
        env = {**os.environ, "RESULTS": results, "PLATFORMS": platforms}
        return subprocess.run(
            ["bash", "-e", "-c", textwrap.dedent(script)], env=env, capture_output=True
        ).returncode

    def test_all_passed(self):
        self.assertEqual(self.gate("success success success"), 0)

    def test_anything_else_stops_the_release(self):
        for result in ("failure", "cancelled", "abandoned", "timed_out", "skipped"):
            with self.subTest(result=result):
                self.assertNotEqual(self.gate(f"success {result} success"), 0)

    def test_single_platform_skips_the_other_tests(self):
        self.assertEqual(self.gate("success skipped success", "ios"), 0)
        self.assertNotEqual(self.gate("success skipped abandoned", "ios"), 0)


class ReleaseCommandTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.log = Path(tmp.name) / "log"
        gh = Path(tmp.name) / "gh"
        gh.write_text(f'#!/bin/sh\necho "$@" >> "{self.log}"\n[ "$2" = list ] && wc -l < "{self.log}"\nexit 0\n')
        gh.chmod(0o755)
        self.path = f"{tmp.name}:{os.environ['PATH']}"

    def run_command(self, *args):
        result = subprocess.run(
            ["bash", str(ROOT / "tools/release.sh"), *args],
            env={**os.environ, "PATH": self.path},
            capture_output=True,
            text=True,
        )
        return result, self.log.read_text() if self.log.exists() else ""

    def test_rehearse_never_asks_for_a_real_release(self):
        result, calls = self.run_command("rehearse", "1.3.0", "--branch", "topic")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("mode=Rehearsal (uploads nothing)", calls)
        self.assertIn("--ref topic", calls)
        self.assertNotIn("Release to testers", calls)

    def test_testers_starts_from_main(self):
        result, calls = self.run_command("testers", "--only", "android")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--ref main -f mode=Release to testers -f version= -f platforms=android", calls)

    def test_public_release_only_starts_the_workflow_that_asks(self):
        result, calls = self.run_command("public", "1.3.0", "--notes", "Faster and safer")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("workflow run public-release.yml", calls)
        self.assertIn("version=1.3.0 -f whats_new=Faster and safer -f where=all", calls)

    def test_mistakes_start_nothing(self):
        for args in ([], ["android"], ["testers", "v1"], ["testers", "--branch", "x"], ["testers", "--only", "windows"],
                     ["public", "1.3.0"], ["public", "--notes", "x"], ["public", "1.3.0", "--notes", "x", "--only", "ios"]):
            with self.subTest(args=args):
                result, calls = self.run_command(*args)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(calls, "")

    def test_modes_match_the_workflow(self):
        workflow = (ROOT / ".github/workflows/release-all.yml").read_text()
        for mode in ("Rehearsal (uploads nothing)", "Release to testers"):
            self.assertIn(f'- "{mode}"', workflow)


if __name__ == "__main__":
    unittest.main()
