# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Print the failures in an xcresult test summary, crashes included.

Usage: test_summary.py SUMMARY.json
The JSON comes from `xcrun xcresulttool get test-results summary --path X.xcresult`.
"""

import json
import sys

MAX_TEXT = 400


def totals(summary):
    keys = ("totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
    counts = ", ".join(f"{key} {summary.get(key, '?')}" for key in keys)
    return f"{summary.get('result', 'Unknown')}: {counts}"


def failures(summary):
    """One line per failure, `test: text`, sorted by test."""
    lines = []
    for failure in summary.get("testFailures", []):
        test = failure.get("testIdentifierString") or failure.get("testName") or "unknown test"
        text = " ".join(str(failure.get("failureText", "")).split())
        if len(text) > MAX_TEXT:
            text = text[:MAX_TEXT] + "…"
        lines.append(f"{test}: {text}")
    return sorted(lines)


def main(argv):
    if len(argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    try:
        with open(argv[1], encoding="utf-8") as handle:
            summary = json.load(handle)
    except (OSError, ValueError) as error:
        print(f"No test summary: {error}")
        return 1
    print(totals(summary))
    for line in failures(summary):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
