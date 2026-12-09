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

    def test_parse_known_skips_comments_and_keeps_reasons(self):
        known = subject.parse_known("# header\n\nRouteTests/testB()  slow runner; run 1\nOther/testC()\n")
        self.assertEqual(known, {"RouteTests/testB()": "slow runner; run 1", "Other/testC()": ""})

    def test_report_with_only_known_failures(self):
        known = {"RouteTests/testB()": "", "HistoryTests/testA()": ""}
        lines, status = subject.report(SUMMARY, known)
        self.assertEqual(status, subject.ONLY_KNOWN_FAILURES)
        self.assertIn("Known upstream failures (2), see the known-failures list:", lines)
        self.assertFalse(any(line.startswith("New failures") for line in lines))

    def test_report_with_a_new_failure(self):
        lines, status = subject.report(SUMMARY, {"RouteTests/testB()": ""})
        self.assertEqual(status, 1)
        self.assertIn("New failures (1):", lines)
        self.assertIn("  HistoryTests/testA(): Crash: Client: Fatal error: Index out of range", lines)

    def test_report_names_known_failures_that_did_not_fail(self):
        summary = {"result": "Passed", "testFailures": []}
        lines, status = subject.report(summary, {"RouteTests/testB()": ""})
        self.assertEqual(status, 0)
        self.assertTrue(lines[-1].endswith(": RouteTests/testB()"))

    def test_main_with_known_list(self):
        with tempfile.TemporaryDirectory() as folder:
            summary_path = Path(folder) / "summary.json"
            summary_path.write_text(json.dumps(SUMMARY))
            known_path = Path(folder) / "known.txt"
            known_path.write_text("RouteTests/testB()  reason\n")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main(["test_summary.py", str(summary_path), str(known_path)])
                missing = subject.main(["test_summary.py", str(summary_path), str(Path(folder) / "none.txt")])
        self.assertEqual(status, 1)
        self.assertEqual(missing, 1)
        self.assertIn("No known-failures list", output.getvalue())

    def test_rerun_tests_lists_new_failures_without_parentheses(self):
        self.assertEqual(subject.rerun_tests(SUMMARY, {"RouteTests/testB()": ""}), ["HistoryTests/testA"])
        self.assertEqual(subject.rerun_tests(SUMMARY, {}), ["HistoryTests/testA", "RouteTests/testB"])

    def test_rerun_tests_is_empty_for_too_many_or_unnamed_failures(self):
        many = {"testFailures": [{"testIdentifierString": f"Tests/test{index}()"}
                                 for index in range(subject.MAX_RERUN + 1)]}
        self.assertEqual(subject.rerun_tests(many, {}), [])
        unnamed = {"testFailures": [{"testIdentifierString": "Tests/testA()"}, {"testName": "Client crashed"}]}
        self.assertEqual(subject.rerun_tests(unnamed, {}), [])

    def test_main_writes_rerun_list(self):
        with tempfile.TemporaryDirectory() as folder:
            summary_path = Path(folder) / "summary.json"
            summary_path.write_text(json.dumps(SUMMARY))
            known_path = Path(folder) / "known.txt"
            known_path.write_text("RouteTests/testB()  reason\n")
            rerun_path = Path(folder) / "rerun.txt"
            with redirect_stdout(io.StringIO()):
                status = subject.main(["test_summary.py", str(summary_path), str(known_path), str(rerun_path)])
            self.assertEqual(status, 1)
            self.assertEqual(rerun_path.read_text(), "HistoryTests/testA\n")

    def test_repository_known_list_parses(self):
        path = Path(__file__).resolve().parents[1] / "ci" / "known-test-failures.txt"
        known = subject.parse_known(path.read_text(encoding="utf-8"))
        self.assertTrue(known)
        for test, reason in known.items():
            self.assertRegex(test, r"^[A-Za-z0-9_]+/[A-Za-z0-9_]+\(\)$")
            self.assertIn("baseline run", reason)


if __name__ == "__main__":
    unittest.main()
