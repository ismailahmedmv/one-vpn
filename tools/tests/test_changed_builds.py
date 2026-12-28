import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import changed_builds  # noqa: E402


def picked(*files):
    return {build for build, needed in changed_builds.pick(list(files)).items() if needed}


class PickBuilds(unittest.TestCase):
    def test_each_app_builds_only_for_its_own_files(self):
        self.assertEqual(picked("android/app/build.gradle.kts"), {"android"})
        self.assertEqual(picked("ios/OneVPN/VPN/VPNStore.swift"), {"ios"})
        self.assertEqual(picked("macos/OneVPNMac/App.swift"), {"macos"})
        self.assertEqual(picked("desktop/ui/index.html"), {"desktop", "web"})
        self.assertIn("macos", picked("tools/build_mac_icon.py"))
        self.assertEqual(picked("extensions/browser/popup.js"), {"browser", "web"})

    def test_shared_code_builds_every_app_that_uses_it(self):
        self.assertEqual(picked("ios/OneVPN/Shared/deep/Theme.swift"), {"ios", "macos"})
        self.assertEqual(picked("core/mobile/padding.go"), {"ios", "android", "desktop"})
        self.assertEqual(picked("core/mobile/socks_tun_test.go"), {"ios", "android", "desktop", "tor"})
        self.assertEqual(picked("core/tor/src/lib.rs"), {"ios", "android", "macos", "desktop", "tor"})
        self.assertEqual(picked("tools/routing/ad-domains.txt"), {"ios", "android", "desktop", "browser"})

    def test_documents_build_nothing(self):
        self.assertEqual(picked("README.md", "docs/qa-report.md"), set())

    def test_unknown_changes_build_everything(self):
        everything = set(changed_builds.PATHS)
        self.assertEqual({b for b, n in changed_builds.pick(None).items() if n}, everything)
        self.assertIsNone(changed_builds.changed_since(""))
        self.assertIsNone(changed_builds.changed_since("not-a-commit"))
        self.assertEqual(picked(".github/workflows/builds.yml"), everything)

    def test_every_listed_workflow_exists(self):
        for patterns in changed_builds.PATHS.values():
            for pattern in patterns:
                if pattern.startswith(".github/"):
                    self.assertTrue((ROOT / pattern).is_file(), pattern)


if __name__ == "__main__":
    unittest.main()
