#!/usr/bin/env python3
"""Run every check that this computer can do before a push, and print one line for each.

  python3 checks/before_push.py         the checks that the changes since main need
  python3 checks/before_push.py --all   every check

The output of a check is only shown when it fails. The iPhone, Android, Mac, Windows and Tor tests
run on GitHub after the push: read those with checks/ci_report.py.
Exit code: 0 passed, 1 failed, 3 a tool is missing, so not everything was checked.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHOWN_LINES = 30
PYTHON = sys.executable


def run(command: list[str], folder: Path = ROOT) -> tuple[bool, str]:
    result = subprocess.run(
        command, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, encoding="utf-8", errors="replace",
    )
    return result.returncode == 0, result.stdout


def same_desktop_pages() -> tuple[bool, str]:
    pages = [ROOT / "desktop/ui/index.html", ROOT / "core/go/pkg/daemon/ui/index.html"]
    same = pages[0].read_bytes() == pages[1].read_bytes()
    return same, "" if same else f"{pages[0].relative_to(ROOT)} and {pages[1].relative_to(ROOT)} differ"


def browser_tests() -> tuple[bool, str]:
    tests = sorted(str(path) for path in (ROOT / "extensions/browser/tests").glob("*.test.js"))
    if not tests:
        return False, "No browser extension tests were found"
    return run(["node", "--test", *tests])


def phone_core_tests() -> tuple[bool, str]:
    # "go mod tidy" writes to the folder, so it works on a copy.
    # The live tests stay out: they register a device, which accepts Cloudflare's terms.
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / "mobile"
        shutil.copytree(ROOT / "core/mobile", copy)
        passed, output = run(["go", "mod", "tidy"], copy)
        return run(["go", "test", "./..."], copy) if passed else (passed, output)


# Name, the changed paths that need it (none means always), the tool it needs, and what to run.
CHECKS = [
    ("Repository rules", [], None, lambda: run([PYTHON, "tools/check_guardrails.py"])),
    ("Routing lists", [], None, lambda: run([PYTHON, "tools/build_routing_lists.py", "--check"])),
    ("Desktop pages are the same", [], None, same_desktop_pages),
    ("Release and build tools", ["tools/"], None,
     lambda: run([PYTHON, "-m", "unittest", "discover", "-s", "tools/tests"])),
    ("Check scripts", ["checks/"], None,
     lambda: run([PYTHON, "-m", "unittest", "discover", "-s", "checks/tests"])),
    ("Desktop core, leaks and kill switch", ["core/go/", "desktop/"], "go",
     lambda: run(["go", "test", "./..."], ROOT / "core/go")),
    ("Phone core and leaks", ["core/mobile/"], "go", phone_core_tests),
    ("Browser extension rules", ["extensions/browser/", "tools/routing/"], "node",
     lambda: run([PYTHON, "extensions/browser/validate_extension.py"])),
    ("Browser extension tests", ["extensions/browser/"], "node", browser_tests),
]


def changed_files() -> list[str] | None:
    """Everything that differs from main, saved or not. None means unknown."""
    base = subprocess.run(["git", "merge-base", "origin/main", "HEAD"], cwd=ROOT, capture_output=True, text=True)
    if base.returncode != 0:
        return None
    files: list[str] = []
    for command in (
        ["git", "diff", "--name-only", "--no-renames", "-z", base.stdout.strip(), "--"],
        ["git", "ls-files", "--others", "--exclude-standard", "-z"],
    ):
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        if result.returncode != 0:
            return None
        files += [name for name in result.stdout.split("\0") if name]
    return files


def needed(paths: list[str], files: list[str] | None) -> bool:
    return not paths or files is None or any(name.startswith(path) for name in files for path in paths)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--all", action="store_true")
    files = None if parser.parse_args().all else changed_files()

    def do(check) -> tuple[str, str, str]:
        name, paths, tool, action = check
        if not needed(paths, files):
            return name, "not needed", ""
        if tool and not shutil.which(tool):
            return name, "NOT RUN", f"{tool} is not installed"
        start = time.monotonic()
        try:
            passed, output = action()
        except OSError as problem:
            passed, output = False, str(problem)
        return name, f"{'passed' if passed else 'FAILED'} ({time.monotonic() - start:.0f} s)", "" if passed else output

    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(do, CHECKS))

    failed = [result for result in results if result[1].startswith("FAILED")]
    missing = [result for result in results if result[1] == "NOT RUN"]
    print("FAILED" if failed else "INCOMPLETE" if missing else "PASSED")
    for name, state, output in results:
        print(f"- {name}: {state}" + (f", {output}" if state == "NOT RUN" else ""))
    for name, _, output in failed:
        lines = output.strip().splitlines()
        print(f"\n{name}:")
        if len(lines) > SHOWN_LINES:
            print(f"... {len(lines) - SHOWN_LINES} earlier lines ...")
        print("\n".join(lines[-SHOWN_LINES:]))
    return 1 if failed else 3 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
