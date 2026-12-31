import contextlib
import io
import json
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import ci_report  # noqa: E402

RUN = {"id": 1, "workflow_id": 7, "event": "pull_request", "name": "Builds", "status": "completed",
       "conclusion": "success", "head_sha": "abcdef1234", "html_url": "https://run"}


def job(name, conclusion="success", status="completed", runner="GitHub Actions 1", number=10):
    return {"id": number, "name": name, "status": status, "conclusion": conclusion, "runner_name": runner,
            "steps": [{"name": "Test", "conclusion": conclusion}], "html_url": "https://job"}


def log(*lines):
    return "\n".join(f"2026-12-28T11:07:09.7973810Z {line}" for line in lines)


class FakeGitHub:
    def __init__(self, jobs, annotation="", job_log=""):
        self.jobs, self.annotation, self.job_log, self.posts = jobs, annotation, job_log, []

    def __call__(self, path, *options):
        if "POST" in options:
            self.posts.append(path)
            return ""
        if "/annotations" in path:
            return json.dumps([{"message": self.annotation}])
        if path.endswith("/logs"):
            return self.job_log
        return json.dumps({"total_count": len(self.jobs), "jobs": self.jobs})


def report(jobs, run=None, rerun=False, **more):
    github = FakeGitHub(jobs, **more)
    out = io.StringIO()
    with mock.patch.object(ci_report, "gh", github), contextlib.redirect_stdout(out):
        code = ci_report.report([{**RUN, **(run or {})}], rerun)
    return code, out.getvalue(), github.posts


DROPPED = "The job was not acquired by Runner of type hosted even after multiple attempts"


class Verdict(unittest.TestCase):
    def test_passes_only_when_a_test_passed(self):
        self.assertEqual(report([job("iPhone")])[0], 0)
        self.assertEqual(report([job("iPhone", "skipped")])[0], 1)

    def test_names_the_skipped_tests_of_a_pass(self):
        code, text, _ = report([job("iPhone"), job("Mac", "skipped")])
        self.assertEqual(code, 0)
        self.assertIn("Skipped, so not tested:\n- Builds: Mac", text)

    def test_results_other_than_success_fail(self):
        for conclusion in ("failure", "timed_out", "cancelled", "abandoned", "action_required", "something_new"):
            code, text, _ = report([job("iPhone"), job("Mac", conclusion)], {"conclusion": "failure"})
            self.assertEqual(code, 1, conclusion)
            self.assertIn(f"Mac [{conclusion}]", text)

    def test_a_run_that_failed_without_a_failed_job_fails(self):
        self.assertEqual(report([], {"conclusion": "startup_failure"})[0], 1)
        self.assertEqual(report([job("iPhone")], {"conclusion": "failure"})[0], 1)

    def test_running_and_missing_tests_are_not_a_pass(self):
        running = {"status": "in_progress", "conclusion": None}
        self.assertEqual(report([job("iPhone"), job("Mac", None, "queued")], running)[0], 3)
        self.assertEqual(report([job("iPhone")], running)[0], 3)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(ci_report.report([], False), 3)

    def test_an_incomplete_answer_is_refused(self):
        answers = [json.dumps({"total_count": 2, "jobs": [job("iPhone")]}), json.dumps({"total_count": 2, "jobs": []})]
        with mock.patch.object(ci_report, "gh", side_effect=answers), self.assertRaises(ci_report.CannotCheck):
            ci_report.gh_list("actions/runs/1/jobs", "jobs")


class DroppedJobs(unittest.TestCase):
    dropped = [job("iPhone"), job("Mac", "cancelled", runner="")]

    def test_a_dropped_job_is_not_a_pass(self):
        code, text, posts = report(self.dropped, {"conclusion": "failure"}, annotation=DROPPED)
        self.assertEqual((code, posts), (1, []))
        self.assertIn("1 never got a machine", text)

    def test_is_started_again_only_when_asked_and_nothing_failed(self):
        code, _, posts = report(self.dropped, {"conclusion": "failure"}, rerun=True, annotation=DROPPED)
        self.assertEqual((code, posts), (3, ["actions/runs/1/rerun-failed-jobs"]))
        code, _, posts = report([*self.dropped, job("Android", "failure")], {"conclusion": "failure"},
                                rerun=True, annotation=DROPPED)
        self.assertEqual((code, posts), (1, []))


    def test_the_release_gate_does_not_hide_a_dropped_job(self):
        gate = job("All tests passed", "failure")
        failure = {"conclusion": "failure"}
        code, _, posts = report([*self.dropped, gate], failure, rerun=True, annotation=DROPPED)
        self.assertEqual((code, posts), (3, ["actions/runs/1/rerun-failed-jobs"]))
        code, _, posts = report([*self.dropped, gate, job("Android", "failure")], failure,
                                rerun=True, annotation=DROPPED)
        self.assertEqual((code, posts), (1, []))
        code, _, posts = report([job("iPhone"), gate], failure, rerun=True, annotation=DROPPED)
        self.assertEqual((code, posts), (1, []))


class TellingLines(unittest.TestCase):
    """Logs shortened from real failed runs."""

    def test_xcode(self):
        self.assertEqual(ci_report.telling_lines(log(
            "##[group]Run xcodebuild test", "\x1b[36;1mecho \"error: from the script\"\x1b[0m", "##[endgroup]",
            "Test Suite 'All tests' started",
            "/" "Users/runner/work/one-vpn/one-vpn/ios/OneVPNUITests/ScreenTests.swift:120: error: -[A b] : No match",
            "** TEST FAILED **", "##[error]Process completed with exit code 65.",
            "##[group]Run actions/upload-artifact@v4", "##[endgroup]", "error: from a later step",
        )), ["ios/OneVPNUITests/ScreenTests.swift:120: error: -[A b] : No match", "** TEST FAILED **"])

    def test_android_emulator(self):
        self.assertEqual(ci_report.telling_lines(log(
            "##[group]Run reactivecircus/android-emulator-runner@v2", "##[endgroup]",
            "##[group]Launch Emulator", "##[endgroup]",
            "1) everyScreenIsAccessible(app.onevpn.ScreenTest)", "java.lang.AssertionError: Not found",
            "\tat org.junit.Assert.fail(Assert.java:89)", "##[error]Android screen tests failed",
        )), ["1) everyScreenIsAccessible(app.onevpn.ScreenTest)", "java.lang.AssertionError: Not found",
             "Android screen tests failed"])

    def test_go_keeps_the_reason_before_the_failed_test(self):
        self.assertEqual(ci_report.telling_lines(log(
            "##[group]Run go test -v ./...", "##[endgroup]", "=== RUN   TestOK", "    a_test.go:5: fine",
            "--- PASS: TestOK (0.00s)", "=== RUN   TestLeak", "    leak_test.go:40: reached the internet directly",
            "--- FAIL: TestLeak (0.10s)", "##[error]Process completed with exit code 1.",
        )), ["leak_test.go:40: reached the internet directly", "--- FAIL: TestLeak (0.10s)"])

    def test_scripts_in_this_folder(self):
        self.assertEqual(ci_report.telling_lines(log(
            "##[group]Run x", "##[endgroup]", "FAILED", "- Off: FAILED, no internet", "- No crash: passed",
            "##[error]Process completed with exit code 1.",
        )), ["- Off: FAILED, no internet"])

    def test_unknown_tools_show_the_last_lines_without_the_settings(self):
        self.assertEqual(ci_report.telling_lines(log(
            "##[group]Run ./scan", "env:", "  VERSION: 1", "##[endgroup]", "leaks found: 1",
            "##[error]Process completed with exit code 1.",
        )), ["leaks found: 1"])

    def test_long_lists_are_cut(self):
        lines = ci_report.telling_lines(log(
            "##[group]Run scan", "##[endgroup]", *(f"NEW finding {n}" for n in range(50)), "##[error]New findings"))
        self.assertEqual(len(lines), ci_report.MAX_LINES + 1)
        self.assertEqual(lines[-1], "New findings")


if __name__ == "__main__":
    unittest.main()
