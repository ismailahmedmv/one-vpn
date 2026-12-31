#!/usr/bin/env python3
"""Sum up GitHub's test runs as a short pass or fail result, with details only for failures.

  python3 checks/ci_report.py                 the newest commit of the current branch on GitHub
  python3 checks/ci_report.py --pr 15         a pull request
  python3 checks/ci_report.py --branch main   a branch
  python3 checks/ci_report.py --run 12345     one run, such as a release rehearsal

  --rerun-dropped   run a run again when all it lacks is jobs that GitHub never gave a machine

Only jobs that GitHub reports as a success count as passed. Jobs that did not run are always named.
Exit code: 0 passed, 1 failed, 2 could not check, 3 not finished. Needs the GitHub CLI (gh).
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys

REPO = "repos/ismailahmedmv/one-vpn"
# Only repeats the result of the other jobs, so it fails whenever one of them was dropped.
GATE = "All tests passed"
MAX_LINES = 12
MAX_WIDTH = 300

ANSI = re.compile(r"\x1b\[[0-9;]*m")
TIMESTAMP = re.compile(r"^\ufeff?\d{4}-\d\d-\d\dT[\d:.]+Z ?")
# Split in two so that the guardrails don't take it for a path on someone's own computer.
RUNNER_PATH = re.compile(r"(?:file://)?(?:/" + r"Users/runner|/home/runner|D:\\a)[/\\](?:work[/\\])?one-vpn[/\\]one-vpn[/\\]")
# Lines that say what went wrong, for each tool the workflows use.
TELLING = re.compile(
    r"error: |^e: "  # Xcode, Swift, C, Kotlin
    r"|^error(\[E\d+\])?:|panicked at "  # Rust
    r"|^\s*--- FAIL: |^panic: |^fatal error: |^\s*\S+\.go:\d+:\d+: "  # Go
    r"|^\d+\) \w+\(|^[\w.$]*(AssertionError|Exception|Error): "  # Android instrumentation
    r"|^\S+ > .+ FAILED$|^Execution failed for "  # Gradle
    r"|^\s*not ok \d|^\s*✖ "  # Node
    r"|^(FAIL|ERROR): |^  - \["  # Python tests, guardrails
    r"|^NEW "  # security scans
    r"|^- .+: (FAILED|NOT TESTED)|^COULD NOT CHECK: "  # the scripts in this folder
    r"|^\*\* .+ FAILED \*\*$"
)
GO_TEST_LOG = re.compile(r"^\s+\S+_test\.go:\d+: ")


class CannotCheck(Exception):
    pass


def gh(path: str, *options: str) -> str:
    try:
        result = subprocess.run(
            ["gh", "api", *options, f"{REPO}/{path}"],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
        )
    except FileNotFoundError:
        raise CannotCheck("the GitHub CLI (gh) is not installed") from None
    if result.returncode != 0:
        raise CannotCheck(f"GitHub refused {path}: {result.stderr.strip()[:300]}")
    return result.stdout


def gh_list(path: str, key: str) -> list[dict]:
    """Read every page, and refuse to report on a list that came back incomplete."""
    items: list[dict] = []
    page = 1
    while True:
        joiner = "&" if "?" in path else "?"
        data = json.loads(gh(f"{path}{joiner}per_page=100&page={page}"))
        items += data[key]
        if len(items) >= data["total_count"]:
            return items
        if not data[key]:
            raise CannotCheck(f"GitHub sent {len(items)} of {data['total_count']} {key}")
        page += 1


def telling_lines(log: str) -> list[str]:
    """Pick the lines of a job's log that say why it failed."""
    lines = []
    for raw in log.splitlines():
        line = TIMESTAMP.sub("", raw)
        if line.startswith("\x1b[36;1m"):  # the script itself, echoed before it runs
            continue
        lines.append(RUNNER_PATH.sub("", ANSI.sub("", line)).rstrip())

    picked: list[str] = []
    start = 0
    in_header = False  # GitHub prints a step's script and settings before running it
    failed_steps = []
    for index, line in enumerate(lines):
        if line.startswith("##[group]Run "):
            start = index + 1
            in_header = True
        elif in_header and line.startswith("##[endgroup]"):
            start = index + 1
            in_header = False
        elif line.startswith("##[error]"):
            if failed_steps and failed_steps[-1][0] == start:
                failed_steps[-1] = (start, index)
            else:
                failed_steps.append((start, index))

    for start, end in failed_steps:
        step = lines[start:end + 1]
        found: list[str] = []
        for index, line in enumerate(step):
            if line.startswith("##[error]"):
                if "Process completed with exit code" not in line:
                    found.append(line.removeprefix("##[error]"))
            elif TELLING.search(line):
                if line.lstrip().startswith("--- FAIL: "):  # Go prints the reasons just before it
                    reasons = []
                    for before in reversed(step[max(0, index - 5):index]):
                        if not GO_TEST_LOG.match(before):
                            break
                        reasons.insert(0, before)
                    found += reasons
                found.append(line)
        if not found:
            found = [line for line in step[:-1] if line and not line.startswith("##[")][-8:]
        picked += found

    unique = list(dict.fromkeys(line.strip()[:MAX_WIDTH] for line in picked if line.strip()))
    if len(unique) > MAX_LINES:
        # Keep the end too: it often holds the total.
        left_out = len(unique) - MAX_LINES
        unique = unique[:MAX_LINES - 2] + [f"... {left_out} more lines ..."] + unique[-2:]
    return unique


def was_dropped(job: dict) -> bool:
    """True if GitHub gave up looking for a machine, so the job never ran."""
    if job["conclusion"] in ("success", "skipped") or job.get("runner_name"):
        return False
    notes = json.loads(gh(f"check-runs/{job['id']}/annotations"))
    return any("not acquired by Runner" in (note.get("message") or "") for note in notes)


def newest_runs(sha: str) -> list[dict]:
    """The newest run of each workflow for a commit. A pull request also starts some on push."""
    newest: dict[tuple, dict] = {}
    for run in gh_list(f"actions/runs?head_sha={sha}", "workflow_runs"):
        key = (run["workflow_id"], run["event"])
        if key not in newest or run["id"] > newest[key]["id"]:
            newest[key] = run
    return sorted(newest.values(), key=lambda run: run["name"])


def current_branch() -> str:
    result = subprocess.run(["git", "branch", "--show-current"], capture_output=True, text=True)
    if not result.stdout.strip():
        raise CannotCheck("no branch is checked out: use --pr, --branch or --run")
    return result.stdout.strip()


def report(runs: list[dict], rerun_dropped: bool) -> int:
    if not runs:
        print("NOT FINISHED: GitHub has not started any test for this commit.")
        return 3

    passed = 0
    failed: list[str] = []
    dropped: list[str] = []
    waiting: list[str] = []
    skipped: list[str] = []
    rerun: list[str] = []
    for run in runs:
        jobs = gh_list(f"actions/runs/{run['id']}/jobs", "jobs")
        failures_before = len(failed)
        run_dropped = False
        gate_failures: list[str] = []
        for job in jobs:
            name = f"{run['name']}: {job['name']}"
            if job["status"] != "completed":
                waiting.append(f"{name} ({job['status'].replace('_', ' ')})")
            elif job["conclusion"] == "success":
                passed += 1
            elif job["conclusion"] == "skipped":
                skipped.append(name)
            elif was_dropped(job):
                run_dropped = True
                dropped.append(name)
            else:
                steps = [s["name"] for s in job.get("steps") or [] if s["conclusion"] not in ("success", "skipped", None)]
                text = [f"{name} [{job['conclusion']}]" + (f", step: {steps[0]}" if steps else "")]
                if job.get("runner_name"):
                    try:
                        text += [f"    {line}" for line in telling_lines(gh(f"actions/jobs/{job['id']}/logs"))]
                    except CannotCheck:
                        text.append("    The log can't be read.")
                text.append(f"    {job['html_url']}")
                failed.append("\n".join(text))
                if job["name"] == GATE and job["conclusion"] == "failure":
                    gate_failures.append(failed[-1])
        if run_dropped and failed[failures_before:] == gate_failures:
            del failed[failures_before:]
        if run["status"] != "completed":
            if not any(job["status"] != "completed" for job in jobs):
                waiting.append(f"{run['name']} (more jobs to come)")
        elif len(failed) == failures_before and not run_dropped and run["conclusion"] not in ("success", "skipped"):
            # For example a workflow file that GitHub can't read has no jobs at all.
            failed.append(f"{run['name']} [{run['conclusion']}]\n    {run['html_url']}")
        elif run_dropped and len(failed) == failures_before and rerun_dropped:
            gh(f"actions/runs/{run['id']}/rerun-failed-jobs", "-X", "POST")
            rerun.append(run["name"])

    if failed or (dropped and not rerun):
        verdict, code = "FAILED", 1
    elif waiting or rerun:
        verdict, code = "NOT FINISHED", 3
    elif not passed:
        verdict, code = "FAILED: no test ran", 1
    else:
        verdict, code = "PASSED", 0

    counts = [f"{passed} passed", f"{len(failed)} failed"]
    if dropped:
        counts.append(f"{len(dropped)} never got a machine")
    if waiting:
        counts.append(f"{len(waiting)} not finished")
    if skipped:
        counts.append(f"{len(skipped)} skipped")
    print(f"{verdict} ({', '.join(counts)}) at commit {runs[0]['head_sha'][:7]}")
    if failed:
        print("\nFailed:")
        for text in failed:
            print(f"- {text}")
    for title, names in (
        ("Never got a machine, so not tested (--rerun-dropped tries again)", dropped),
        ("Started again", rerun),
        ("Not finished", waiting),
        ("Skipped, so not tested", skipped),
    ):
        if names:
            print(f"\n{title}:")
            for name in names:
                print(f"- {name}")
    return code


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    which = parser.add_mutually_exclusive_group()
    which.add_argument("--pr", type=int)
    which.add_argument("--branch")
    which.add_argument("--run", type=int)
    parser.add_argument("--rerun-dropped", action="store_true")
    options = parser.parse_args()
    try:
        if options.run:
            runs = [json.loads(gh(f"actions/runs/{options.run}"))]
        elif options.pr:
            runs = newest_runs(json.loads(gh(f"pulls/{options.pr}"))["head"]["sha"])
        else:
            branch = options.branch or current_branch()
            runs = newest_runs(json.loads(gh(f"branches/{branch}"))["commit"]["sha"])
        return report(runs, options.rerun_dropped)
    except CannotCheck as problem:
        print(f"COULD NOT CHECK: {problem}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
