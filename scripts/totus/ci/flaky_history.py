#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Reports the tests that passed, or skipped themselves, only when run again, in this CI run and the ones before it.

Each test in FLAGGED (`Class/test()<TAB>what happened`, from test_summary.py and the rerun on its own) gets a
warning annotation: "Flaky test", or "Upstream flaky test" when test_lists.py lists it. Earlier runs are read
back from those annotations. A "Flaky test" flagged in THRESHOLD or more of the last RUNS runs (this one
included, counting only runs that ran all the ClientTests: runs of some of them name their step differently)
needs a control run on the upstream base:
until it moves to upstream-flaky-tests.txt, or its fix is listed in fixed-flaky-tests.txt, this script
exits 1. With --partial, for a run of some of the ClientTests, only the tests it flagged are counted (with the
earlier runs of all of them), so a test it did not run cannot fail it.

Totus's own tests get no such allowance: one flagged in this run fails the script at once, and the cause must
be found in the current milestone. They are the tests of classes named Totus..., and the tests Totus added to
upstream classes inside `#if TOTUS`.

Usage: flaky_history.py FLAGGED --repo OWNER/NAME --branch BRANCH --run-id ID [--markdown FILE]
       [--runs 10] [--threshold 3]
Needs `gh` with a token that can read Actions runs and check runs.
"""

import argparse
import json
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
ROOT = Path(__file__).resolve().parents[3]
TESTS = ROOT / "firefox-ios" / "firefox-ios-tests" / "Tests"

import test_lists  # noqa: E402

WORKFLOW = "totus-ci.yml"
TEST_STEP = "Run ClientTests"
RUNS_PAGE = 100
MAX_RUNS_READ = 300
FLAKY_TITLE = "Flaky test"
UPSTREAM_FLAKY_TITLE = "Upstream flaky test"
ANNOTATED_TEST = re.compile(r"^([A-Za-z0-9_]+/[A-Za-z0-9_]+)(\(\))?\b")
TOTUS_TITLE = "Totus test needed a retry"
CLASS = re.compile(r"^(?:@\w+\s+)*(?:(?:final|open|public|internal)\s+)*class\s+(\w+)")
TEST_FUNCTION = re.compile(r"^\s+(?:@\w+\s+)*func\s+(test\w*)\s*\(")
CONDITION = re.compile(r"^\s*#(if|elseif|else|endif)\b\s*(.*)$")


def gh(path):
    output = subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout
    return json.loads(output)


def read_flagged(path):
    """`{test: what happened}` from a FLAGGED file."""
    flagged = {}
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            test, _, what = line.partition("\t")
            if test.strip():
                flagged[test.strip()] = what.strip()
    return flagged


def totus_tests_in(text):
    """`Class/test()` for the tests a Swift file declares inside `#if TOTUS` (or the `#else` of `#if !TOTUS`)."""
    tests, branches, current_class = set(), [], None
    for line in text.splitlines():
        condition = CONDITION.match(line)
        if condition:
            keyword, expression = condition.group(1), condition.group(2).split("//")[0].strip()
            if keyword == "if":
                branches.append((expression, expression == "TOTUS"))
            elif keyword in ("elseif", "else") and branches:
                opening = branches[-1][0]
                branches[-1] = (opening, keyword == "else" and opening == "!TOTUS")
            elif keyword == "endif" and branches:
                branches.pop()
            continue
        declared = CLASS.match(line)
        if declared:
            current_class = declared.group(1)
            continue
        test = TEST_FUNCTION.match(line)
        if test and current_class and any(inside for _, inside in branches):
            tests.add(f"{current_class}/{test.group(1)}()")
    return tests


def totus_tests(root=TESTS):
    found = set()
    for path in sorted(root.rglob("*.swift")) if root.exists() else []:
        found |= totus_tests_in(path.read_text(encoding="utf-8", errors="replace"))
    return found


def is_totus_test(test, added):
    return test.split("/")[0].startswith("Totus") or test in added


def annotated_test(message):
    match = ANNOTATED_TEST.match(message)
    return f"{match.group(1)}()" if match else None


def completed_runs(get, repo, branch, limit):
    """The branch's completed runs, newest first, up to `limit`."""
    page = 1
    while limit > 0:
        runs = get(f"repos/{repo}/actions/workflows/{WORKFLOW}/runs?branch={branch}&status=completed"
                   f"&per_page={RUNS_PAGE}&page={page}").get("workflow_runs", [])
        yield from runs[:limit]
        limit -= len(runs)
        if len(runs) < RUNS_PAGE:
            return
        page += 1


def earlier_runs(get, repo, branch, run_id, count, limit=MAX_RUNS_READ):
    """`(run, flagged tests)` for up to `count` earlier runs on the branch that ran all the ClientTests, among its
    last `limit` runs: most runs run only some of them. A run that ends while the pages are read moves the later
    runs one place down, so a run can come back on the next page; it is counted once."""
    found, seen = [], {str(run_id)}
    for run in completed_runs(get, repo, branch, limit):
        if len(found) == count:
            break
        if str(run["id"]) in seen:
            continue
        seen.add(str(run["id"]))
        tests, ran = set(), False
        for job in get(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100").get("jobs", []):
            steps = {step["name"]: step.get("conclusion") for step in job.get("steps", [])}
            if steps.get(TEST_STEP) not in ("success", "failure"):
                continue
            ran = True
            for annotation in get(f"repos/{repo}/check-runs/{job['id']}/annotations?per_page=100"):
                test = annotated_test(annotation.get("message", ""))
                if annotation.get("title") == FLAKY_TITLE and test:
                    tests.add(test)
        if ran:
            found.append((run, tests))
    return found


def fix_dates(get, repo, fixed):
    """The committer date of each fix commit, keyed by test."""
    return {test: get(f"repos/{repo}/commits/{commit}")["commit"]["committer"]["date"] for test, commit in fixed.items()}


def counts(current, earlier, listed, fixed_since):
    """How many of the runs flagged each unlisted test, ignoring runs older than a test's fix."""
    counter = Counter(test for test in current if test not in listed)
    for run, tests in earlier:
        for test in tests - listed:
            if test not in fixed_since or run["created_at"] >= fixed_since[test]:
                counter[test] += 1
    return counter


def markdown(flagged, listed, counter, total_runs, threshold, needs_control, totus_flagged=(), partial=False):
    text = "### Tests that passed only when run again\n\n"
    if flagged:
        text += "| Test | This run | Lists |\n| --- | --- | --- |\n"
        for test, what in sorted(flagged.items()):
            text += f"| `{test}` | {what} | {'upstream' if test in listed else ''} |\n"
    else:
        text += "None in this run.\n"
    scope = ", for the tests this run of some of the ClientTests flagged" if partial else ""
    text += f"\n**Flagged in the last {total_runs} runs**{scope} (upstream-listed tests not counted):\n\n"
    if counter:
        text += "| Test | Runs |\n| --- | --- |\n"
        text += "".join(f"| `{test}` | {n} |\n" for test, n in counter.most_common())
    else:
        text += "None.\n"
    for test in needs_control:
        text += (f"\n:x: `{test}` was flagged in {counter[test]} of {total_runs} runs (limit {threshold}): run the "
                 "Totus baseline tests workflow for it, then list it in upstream-flaky-tests.txt if it is flaky "
                 "upstream too, or fix it and list the fix in fixed-flaky-tests.txt.\n")
    for test in totus_flagged:
        text += (f"\n:x: `{test}` is a Totus test and passed only when run again: Totus's own tests must pass "
                 "without a retry, so find the cause in this milestone.\n")
    return text


def main(argv=None, get=gh):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("flagged", type=Path)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--branch", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--markdown", type=Path)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--threshold", type=int, default=3)
    parser.add_argument("--known", type=Path, default=test_lists.KNOWN)
    parser.add_argument("--upstream-flaky", type=Path, default=test_lists.FLAKY)
    parser.add_argument("--fixed", type=Path, default=test_lists.FIXED)
    parser.add_argument("--tests", type=Path, default=TESTS, help="test sources, to find Totus's own tests")
    parser.add_argument("--partial", action="store_true", help="only some of the ClientTests ran")
    args = parser.parse_args(argv)

    flagged = read_flagged(args.flagged)
    listed = set(test_lists.load(args.known)[0]) | set(test_lists.load(args.upstream_flaky)[0])
    added = totus_tests(args.tests)
    totus_flagged = sorted(test for test in flagged if is_totus_test(test, added))
    for test, what in sorted(flagged.items()):
        if test in totus_flagged:
            print(f"::error title={TOTUS_TITLE}::{test}: {what}. Totus's own tests must pass without a retry: "
                  "find the cause in this milestone")
            continue
        title = UPSTREAM_FLAKY_TITLE if test in listed else FLAKY_TITLE
        print(f"::warning title={title}::{test}: {what}")

    others = {test: what for test, what in flagged.items() if test not in totus_flagged}
    if args.partial and not set(others) - listed:
        print("Only some of the ClientTests ran, and none of the tests to count needed a retry")
        if args.markdown:
            with args.markdown.open("a", encoding="utf-8") as handle:
                handle.write(markdown(flagged, listed, {}, 1, args.threshold, [], totus_flagged, partial=True))
        return 1 if totus_flagged else 0
    try:
        earlier = earlier_runs(get, args.repo, args.branch, args.run_id, args.runs - 1)
        fixed_since = fix_dates(get, args.repo, test_lists.load(args.fixed, fixed=True)[0])
    except (subprocess.CalledProcessError, OSError, KeyError, ValueError) as error:
        print(f"::warning title=Flaky test history::Could not read earlier runs: {error}")
        return 1 if totus_flagged else 0
    counter = counts(others, earlier, listed, fixed_since)
    if args.partial:
        counter = Counter({test: n for test, n in counter.items() if test in others})
    total_runs = len(earlier) + 1
    needs_control = sorted(test for test, n in counter.items() if n >= args.threshold)

    print(f"Flagged in the last {total_runs} runs{' (the tests this run flagged)' if args.partial else ''}:")
    for test, n in counter.most_common():
        print(f"  {n}  {test}")
    for test in needs_control:
        print(f"::error title=Flaky test needs a control run::{test} was flagged in {counter[test]} of "
              f"{total_runs} runs; run it on the upstream base (Totus baseline tests)")
    if args.markdown:
        with args.markdown.open("a", encoding="utf-8") as handle:
            handle.write(markdown(flagged, listed, counter, total_runs, args.threshold, needs_control,
                                  totus_flagged, args.partial))
    return 1 if needs_control or totus_flagged else 0


if __name__ == "__main__":
    sys.exit(main())
