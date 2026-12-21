# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Print the failures in an xcresult test summary, crashes included.

Usage:
  test_summary.py SUMMARY.json [--log FILE --flagged FILE] [--counts]
  test_summary.py SUMMARY.json --known FILE --flaky FILE [--log FILE] [--rerun FILE] [--flagged FILE] [--markdown FILE]
                  [--partial]
  test_summary.py SUMMARY.json --reran FILE --log FILE --flagged FILE

The JSON comes from `xcrun xcresulttool get test-results summary --path X.xcresult`.

Without lists it only prints, and exits 0 once the summary is read. With them (known-test-failures.txt and
upstream-flaky-tests.txt, see test_lists.py) it sorts failures into known upstream failures, upstream-flaky
tests and new failures, and exits 0 when nothing failed, 3 when only listed tests failed, and 1 when another
test failed.
  --log       xcodebuild's output: tests that failed and then passed, or skipped themselves, on xcodebuild's retry
              go to --flagged
  --rerun     write the new failures to run again on their own, one `Class/test` per line; the file is left
              empty when there are none or too many
  --flagged   write `Class/test()<TAB>what happened` for each test that passed, or skipped itself, only on
              xcodebuild's retry, with or without the lists. xcodebuild counts a retry that skips itself as a
              success, so its exit status hides the failure
  --counts    with --log and without the lists: how many times each test that ran more than once passed and
              failed, for runs with xcodebuild's -test-iterations
  --markdown  append the result to this file, e.g. $GITHUB_STEP_SUMMARY
  --partial   only some of the tests ran: known failures that did not fail are not named, as they may not have run
  --reran     the tests in this file (`Class/test` per line) were run again on their own and --log is that run's
              output: each one that passed, or skipped itself, is added to --flagged; exits 1 when one failed or
              did not run
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import test_lists  # noqa: E402

MAX_TEXT = 400
ONLY_LISTED_FAILURES = 3
MAX_RERUN = 5
TEST_ID = re.compile(r"^([A-Za-z0-9_]+/[A-Za-z0-9_]+)\(\)$")
LOG_RESULT = re.compile(
    r"Test [Cc]ase '(?:-\[(?:\w+\.)*(\w+) (\w+)\]|(?:\w+\.)*?(\w+)\.(\w+)\(\))' (passed|failed|skipped)")
RETRY_PASS = "failed, then passed on xcodebuild's retry"
RETRY_SKIP = "failed, then skipped itself on xcodebuild's retry"
RERAN = "failed in the full run, {} when run on its own"


def totals(summary):
    keys = ("totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
    counts = ", ".join(f"{key} {summary.get(key, '?')}" for key in keys)
    return f"{summary.get('result', 'Unknown')}: {counts}"


def failed_tests(summary):
    """`(test, text)` for each failure, sorted by test; the text is shortened to one line."""
    found = []
    for failure in summary.get("testFailures", []):
        test = failure.get("testIdentifierString") or failure.get("testName") or "unknown test"
        text = " ".join(str(failure.get("failureText", "")).split())
        if len(text) > MAX_TEXT:
            text = text[:MAX_TEXT] + "…"
        found.append((test, text))
    return sorted(found)


def failures(summary):
    """One line per failure, `test: text`, sorted by test."""
    return [f"{test}: {text}" for test, text in failed_tests(summary)]


def log_results(log):
    """`(Class/test, passed|failed|skipped)` for each result in xcodebuild's output, in order."""
    for match in LOG_RESULT.finditer(log):
        cls, name = (match.group(1), match.group(2)) if match.group(1) else (match.group(3), match.group(4))
        yield f"{cls}/{name}", match.group(5)


def retried(log, outcome):
    """Tests that failed at least once in xcodebuild's output and ended with `outcome` the last time they ran."""
    last, failed = {}, set()
    for test, result in log_results(log):
        last[test] = result
        if result == "failed":
            failed.add(test)
    return sorted(f"{test}()" for test in failed if last[test] == outcome)


def retried_passes(log):
    """Tests that failed at least once in xcodebuild's output and passed the last time they ran."""
    return retried(log, "passed")


def retried_skips(log):
    """Tests that failed at least once in xcodebuild's output and skipped themselves the last time they ran."""
    return retried(log, "skipped")


def flagged_lines(log):
    """`Class/test()<TAB>what happened` for each test that passed, or skipped itself, only on xcodebuild's retry."""
    return sorted([f"{test}\t{RETRY_PASS}\n" for test in retried_passes(log)]
                  + [f"{test}\t{RETRY_SKIP}\n" for test in retried_skips(log)])


def run_counts(log):
    """`{Class/test: (passed, failed)}` for each test that ran more than once in xcodebuild's output."""
    counts = {}
    for test, result in log_results(log):
        passed, failed, runs = counts.get(test, (0, 0, 0))
        counts[test] = (passed + (result == "passed"), failed + (result == "failed"), runs + 1)
    return {test: (passed, failed) for test, (passed, failed, runs) in sorted(counts.items()) if runs > 1}


def count_lines(log):
    return [f"{test}(): {passed} passed, {failed} failed" for test, (passed, failed) in run_counts(log).items()]


def rerun_outcomes(log, tests):
    """`{Class/test: its last result in xcodebuild's output, or None when it did not run}`."""
    last = dict(log_results(log))
    return {test: last.get(test) for test in tests}


def record_reruns(tests_path, log_path, flagged_path):
    """Adds each test that passed or skipped itself when run again on its own to FLAGGED; 1 if one did not."""
    tests = [line.strip() for line in read_text(tests_path).splitlines() if line.strip()]
    status = 0
    with flagged_path.open("a", encoding="utf-8") as handle:
        for test, result in rerun_outcomes(read_text(log_path), tests).items():
            print(f"{test}: {result or 'did not run'} when run on its own")
            if result in ("passed", "skipped"):
                handle.write(f"{test}()\t{RERAN.format(result)}\n")
            else:
                status = 1
    return status


def read_text(path):
    return path.read_text(encoding="utf-8", errors="replace") if path and path.exists() else ""


def sort_failures(summary, known, flaky):
    found = failed_tests(summary)
    return ([line for line in found if line[0] in known],
            [line for line in found if line[0] in flaky],
            [line for line in found if line[0] not in known and line[0] not in flaky])


def report(summary, known, flaky, partial=False):
    """Lines to print and the exit status for a summary checked against the lists."""
    expected, upstream_flaky, new = sort_failures(summary, known, flaky)
    failed = {test for test, _ in failed_tests(summary)}
    lines = [totals(summary)]
    for title, group in (("Known upstream failures", expected), ("Upstream-flaky tests that failed", upstream_flaky),
                         ("New failures", new)):
        if group:
            lines.append(f"{title} ({len(group)}):")
            lines += [f"  {test}: {text}" for test, text in group]
    if not partial:
        lines += [f"Known failure did not fail this run, check whether it can leave the list: {test}"
                  for test in sorted(set(known) - failed)]
    if new:
        return lines, 1
    return lines, ONLY_LISTED_FAILURES if expected or upstream_flaky else 0


def markdown(summary, known, flaky):
    expected, upstream_flaky, new = sort_failures(summary, known, flaky)
    text = f"### ClientTests\n\n{totals(summary)}\n"
    for title, group in (("New failures", new), ("Known upstream failures (known-test-failures.txt)", expected),
                         ("Upstream-flaky tests that failed (upstream-flaky-tests.txt)", upstream_flaky)):
        if group:
            text += f"\n**{title}: {len(group)}**\n\n"
            text += "".join(f"- `{test}`: {line}\n" for test, line in group)
    return text


def rerun_tests(summary, known, flaky=()):
    """`Class/test` for each new failure, or nothing when there are more than MAX_RERUN of them or one
    of them is not a single test, such as a crash outside a test."""
    new = sorted({test for test, _ in failed_tests(summary) if test not in known and test not in flaky})
    matches = [TEST_ID.match(test) for test in new]
    if len(new) > MAX_RERUN or not all(matches):
        return []
    return [match.group(1) for match in matches]


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("summary")
    for option in ("--known", "--flaky", "--log", "--rerun", "--flagged", "--markdown", "--reran"):
        parser.add_argument(option, type=Path)
    parser.add_argument("--counts", action="store_true")
    parser.add_argument("--partial", action="store_true")
    args = parser.parse_args(argv)
    if args.counts and (args.known or not args.log):
        parser.error("--counts needs --log, and goes without the lists")
    if bool(args.known) != bool(args.flaky):
        parser.error("--known and --flaky go together")
    if args.reran and (args.known or not args.log or not args.flagged):
        parser.error("--reran needs --log and --flagged, and goes without the lists")
    return args


def load_lists(args):
    """`(known, flaky)`, or None when a list is missing."""
    lists = []
    for path in (args.known, args.flaky):
        if not path.exists():
            print(f"No test list: {path}")
            return None
        entries, problems = test_lists.load(path)
        for problem in problems:
            print(f"{path.name} {problem}")
        lists.append(entries)
    return tuple(lists)


def load_summary(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError) as error:
        print(f"No test summary: {error}")
        return None


def main(argv):
    args = parse_args(argv[1:])
    summary = load_summary(args.summary)
    if args.reran:
        if summary is not None:
            print(totals(summary))
        return record_reruns(args.reran, args.log, args.flagged)
    if summary is None:
        return 1
    if args.flagged:
        args.flagged.write_text("".join(flagged_lines(read_text(args.log))), encoding="utf-8")
    if not args.known:
        print(totals(summary))
        for line in failures(summary):
            print(line)
        if args.counts:
            print("Runs of each repeated test:")
            for line in count_lines(read_text(args.log)):
                print(f"  {line}")
        return 0

    lists = load_lists(args)
    if lists is None:
        return 1
    known, flaky = lists
    lines, status = report(summary, known, flaky, args.partial)
    for line in lines:
        print(line)
    if args.rerun:
        args.rerun.write_text("".join(f"{test}\n" for test in rerun_tests(summary, known, flaky)), encoding="utf-8")
    if args.markdown:
        with args.markdown.open("a", encoding="utf-8") as handle:
            handle.write(markdown(summary, known, flaky))
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv))
