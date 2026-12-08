# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import test_summary as subject  # noqa: E402

SUMMARY = {
    "result": "Failed",
    "totalTestCount": 3,
    "passedTests": 1,
    "failedTests": 2,
    "skippedTests": 0,
    "expectedFailures": 0,
    "testFailures": [
        {"testName": "testB()", "testIdentifierString": "RouteTests/testB()", "failureText": "XCTAssertEqual\nfailed"},
        {"testName": "testA()", "testIdentifierString": "HistoryTests/testA()",
         "failureText": "Crash: Client: Fatal error: Index out of range"},
    ],
}


class TestSummaryTests(unittest.TestCase):
    def test_totals(self):
        self.assertEqual(
            subject.totals(SUMMARY),
            "Failed: totalTestCount 3, passedTests 1, failedTests 2, skippedTests 0, expectedFailures 0",
        )

    def test_failures_are_sorted_single_lines(self):
        self.assertEqual(subject.failures(SUMMARY), [
            "HistoryTests/testA(): Crash: Client: Fatal error: Index out of range",
            "RouteTests/testB(): XCTAssertEqual failed",
        ])

    def test_failures_shorten_long_text_and_fall_back_to_test_name(self):
        summary = {"testFailures": [{"testName": "testC()", "failureText": "x" * 500}]}
        (line,) = subject.failures(summary)
        self.assertTrue(line.startswith("testC(): xxx"))
        self.assertTrue(line.endswith("…"))
        self.assertEqual(len(line), len("testC(): ") + subject.MAX_TEXT + 1)

    def test_main_prints_summary(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "summary.json"
            path.write_text(json.dumps(SUMMARY))
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main(["test_summary.py", str(path)])
        self.assertEqual(status, 0)
        self.assertEqual(len(output.getvalue().splitlines()), 3)

    def test_main_reports_missing_file(self):
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main(["test_summary.py", "/nonexistent/summary.json"])
        self.assertEqual(status, 1)
        self.assertIn("No test summary", output.getvalue())


if __name__ == "__main__":
    unittest.main()
