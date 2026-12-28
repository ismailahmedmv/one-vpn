import contextlib
import io
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import before_push  # noqa: E402


def picked(files):
    return {name for name, paths, _, _ in before_push.CHECKS if before_push.needed(paths, files)}


def main(checks, files=()):
    out = io.StringIO()
    with mock.patch.object(before_push, "CHECKS", checks), mock.patch.object(sys, "argv", ["before_push.py"]), \
            mock.patch.object(before_push, "changed_files", lambda: list(files)), contextlib.redirect_stdout(out):
        return before_push.main(), out.getvalue()


class PickChecks(unittest.TestCase):
    always = {"Repository rules", "Routing lists", "Desktop pages are the same"}

    def test_the_required_checks_always_run(self):
        self.assertEqual(picked([]), self.always)

    def test_a_change_adds_its_own_checks(self):
        self.assertEqual(picked(["core/mobile/tunnel.go"]) - self.always, {"Phone core and leaks"})
        self.assertEqual(picked(["core/go/go.mod"]) - self.always, {"Desktop core, leaks and kill switch"})

    def test_unknown_changes_run_everything(self):
        self.assertEqual(len(picked(None)), len(before_push.CHECKS))


class Result(unittest.TestCase):
    good = ("Good", [], None, lambda: (True, "long output"))

    def test_a_pass_hides_the_output(self):
        code, text = main([self.good])
        self.assertEqual(code, 0)
        self.assertNotIn("long output", text)

    def test_a_failure_shows_its_last_lines(self):
        code, text = main([self.good, ("Bad", [], None, lambda: (False, "\n".join(f"line {n}" for n in range(99))))])
        self.assertEqual(code, 1)
        self.assertTrue(text.startswith("FAILED"))
        self.assertIn("line 98", text)
        self.assertNotIn("line 5\n", text)

    def test_a_missing_tool_is_not_a_pass(self):
        code, text = main([self.good, ("Needs a tool", [], "no-such-tool", lambda: (True, ""))])
        self.assertEqual(code, 3)
        self.assertIn("NOT RUN, no-such-tool is not installed", text)


if __name__ == "__main__":
    unittest.main()
