# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Print the failures in an xcresult test summary, crashes included.

Usage: test_summary.py SUMMARY.json [KNOWN_FAILURES.txt [RERUN.txt]]
The JSON comes from `xcrun xcresulttool get test-results summary --path X.xcresult`.

Without a list of known failures it only prints, and exits 0 once the summary is read. With one, it
sorts failures into known and new ones and exits 0 when nothing failed, 3 when only known tests
failed, and 1 when another test failed. With RERUN.txt it also writes there the new failures to run
again on their own, one `Class/test` per line; the file is left empty when there are none or too many.
"""

import json
import re
import sys

MAX_TEXT = 400
ONLY_KNOWN_FAILURES = 3
MAX_RERUN = 5
TEST_ID = re.compile(r"^([A-Za-z0-9_]+/[A-Za-z0-9_]+)\(\)$")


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


def parse_known(text):
    """Map each test in a known-failures list to its reason.

    Each line is `Class/test()` followed by whitespace and the reason; blank lines and lines starting
    with `#` are skipped.
    """
    known = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        test, _, reason = line.partition(" ")
        known[test] = reason.strip()
    return known


def report(summary, known):
    """Lines to print and the exit status for a summary checked against known failures."""
    found = failed_tests(summary)
    new = [f"{test}: {text}" for test, text in found if test not in known]
    expected = [f"{test}: {text}" for test, text in found if test in known]
    failed = {test for test, _ in found}
    lines = [totals(summary)]
    if expected:
        lines.append(f"Known upstream failures ({len(expected)}), see the known-failures list:")
        lines += [f"  {line}" for line in expected]
    if new:
        lines.append(f"New failures ({len(new)}):")
        lines += [f"  {line}" for line in new]
    lines += [f"Known failure did not fail this run, check whether it can leave the list: {test}"
              for test in sorted(set(known) - failed)]
    if new:
        return lines, 1
    return lines, ONLY_KNOWN_FAILURES if expected else 0


def rerun_tests(summary, known):
    """`Class/test` for each new failure, or nothing when there are more than MAX_RERUN of them or one
    of them is not a single test, such as a crash outside a test."""
    new = sorted({test for test, _ in failed_tests(summary) if test not in known})
    matches = [TEST_ID.match(test) for test in new]
    if len(new) > MAX_RERUN or not all(matches):
        return []
    return [match.group(1) for match in matches]


def main(argv):
    if len(argv) not in (2, 3, 4):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    try:
        with open(argv[1], encoding="utf-8") as handle:
            summary = json.load(handle)
    except (OSError, ValueError) as error:
        print(f"No test summary: {error}")
        return 1
    if len(argv) == 2:
        print(totals(summary))
        for line in failures(summary):
            print(line)
        return 0
    try:
        with open(argv[2], encoding="utf-8") as handle:
            known = parse_known(handle.read())
    except OSError as error:
        print(f"No known-failures list: {error}")
        return 1
    lines, status = report(summary, known)
    for line in lines:
        print(line)
    if len(argv) == 4:
        tests = rerun_tests(summary, known)
        with open(argv[3], "w", encoding="utf-8") as handle:
            handle.writelines(f"{test}\n" for test in tests)
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv))
