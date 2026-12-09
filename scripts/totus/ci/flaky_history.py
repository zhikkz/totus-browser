#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Reports the ClientTests that passed only when run again, in this CI run and the ones before it.

Each test in FLAGGED (`Class/test()<TAB>what happened`, from test_summary.py and the rerun on its own) gets a
warning annotation: "Flaky test", or "Upstream flaky test" when test_lists.py lists it. Earlier runs are read
back from those annotations. A "Flaky test" flagged in THRESHOLD or more of the last RUNS runs (this one
included, counting only runs that got as far as the ClientTests) needs a control run on the upstream base:
until it moves to upstream-flaky-tests.txt, or its fix is listed in fixed-flaky-tests.txt, this script
exits 1.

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

import test_lists  # noqa: E402

WORKFLOW = "totus-ci.yml"
TEST_STEP = "Run ClientTests"
FLAKY_TITLE = "Flaky test"
UPSTREAM_FLAKY_TITLE = "Upstream flaky test"
ANNOTATED_TEST = re.compile(r"^([A-Za-z0-9_]+/[A-Za-z0-9_]+)(\(\))?\b")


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


def annotated_test(message):
    match = ANNOTATED_TEST.match(message)
    return f"{match.group(1)}()" if match else None


def earlier_runs(get, repo, branch, run_id, count):
    """`(run, flagged tests)` for up to `count` earlier runs on the branch that ran the ClientTests."""
    runs = get(f"repos/{repo}/actions/workflows/{WORKFLOW}/runs?branch={branch}&status=completed&per_page=50")
    found = []
    for run in runs.get("workflow_runs", []):
        if len(found) == count:
            break
        if str(run["id"]) == str(run_id):
            continue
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


def markdown(flagged, listed, counter, total_runs, threshold, needs_control):
    text = "### Tests that passed only when run again\n\n"
    if flagged:
        text += "| Test | This run | Lists |\n| --- | --- | --- |\n"
        for test, what in sorted(flagged.items()):
            text += f"| `{test}` | {what} | {'upstream' if test in listed else ''} |\n"
    else:
        text += "None in this run.\n"
    text += f"\n**Flagged in the last {total_runs} runs** (upstream-listed tests not counted):\n\n"
    if counter:
        text += "| Test | Runs |\n| --- | --- |\n"
        text += "".join(f"| `{test}` | {n} |\n" for test, n in counter.most_common())
    else:
        text += "None.\n"
    for test in needs_control:
        text += (f"\n:x: `{test}` was flagged in {counter[test]} of {total_runs} runs (limit {threshold}): run the "
                 "Totus baseline tests workflow for it, then list it in upstream-flaky-tests.txt if it is flaky "
                 "upstream too, or fix it and list the fix in fixed-flaky-tests.txt.\n")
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
    args = parser.parse_args(argv)

    flagged = read_flagged(args.flagged)
    listed = set(test_lists.load(args.known)[0]) | set(test_lists.load(args.upstream_flaky)[0])
    for test, what in sorted(flagged.items()):
        title = UPSTREAM_FLAKY_TITLE if test in listed else FLAKY_TITLE
        print(f"::warning title={title}::{test}: {what}")

    try:
        earlier = earlier_runs(get, args.repo, args.branch, args.run_id, args.runs - 1)
        fixed_since = fix_dates(get, args.repo, test_lists.load(args.fixed, fixed=True)[0])
    except (subprocess.CalledProcessError, OSError, KeyError, ValueError) as error:
        print(f"::warning title=Flaky test history::Could not read earlier runs: {error}")
        return 0
    counter = counts(flagged, earlier, listed, fixed_since)
    total_runs = len(earlier) + 1
    needs_control = sorted(test for test, n in counter.items() if n >= args.threshold)

    print(f"Flagged in the last {total_runs} runs:")
    for test, n in counter.most_common():
        print(f"  {n}  {test}")
    for test in needs_control:
        print(f"::error title=Flaky test needs a control run::{test} was flagged in {counter[test]} of "
              f"{total_runs} runs; run it on the upstream base (Totus baseline tests)")
    if args.markdown:
        with args.markdown.open("a", encoding="utf-8") as handle:
            handle.write(markdown(flagged, listed, counter, total_runs, args.threshold, needs_control))
    return 1 if needs_control else 0


if __name__ == "__main__":
    sys.exit(main())
