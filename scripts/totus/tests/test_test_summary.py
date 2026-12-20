# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import json
import sys
import tempfile
import unittest
import unittest.mock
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

COMMIT = "0" * 40
RUN = "https://github.com/owner/repo/actions/runs/1"

LOG = """
Test Case '-[ClientTests.TabManagerTests testLazy]' started.
Test Case '-[ClientTests.TabManagerTests testLazy]' failed (1.204 seconds).
Test Case '-[ClientTests.RouteTests testB]' failed (0.010 seconds).
Test Case '-[ClientTests.TabManagerTests testLazy]' passed (0.300 seconds).
Test Case '-[ClientTests.RouteTests testB]' failed (0.011 seconds).
Test case 'HistoryTests.testRetried()' failed on 'iPhone' (1.0 seconds)
Test case 'HistoryTests.testRetried()' passed on 'iPhone' (0.5 seconds)
Test Case '-[ClientTests.OtherTests testFine]' passed (0.001 seconds).
"""


def entry(test, reason="reason"):
    return f"{test} | {COMMIT} | {RUN} | 2026-12-08 | {reason}\n"


class TestSummaryTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.folder = Path(self.directory.name)
        self.summary = self.folder / "summary.json"
        self.summary.write_text(json.dumps(SUMMARY))
        self.known = self.folder / "known.txt"
        self.flaky = self.folder / "flaky.txt"
        self.known.write_text(entry("RouteTests/testB()"))
        self.flaky.write_text("")

    def tearDown(self):
        self.directory.cleanup()

    def run_main(self, *args):
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main(["test_summary.py", *map(str, args)])
        return status, output.getvalue()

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
        status, output = self.run_main(self.summary)
        self.assertEqual(status, 0)
        self.assertEqual(len(output.splitlines()), 3)

    def test_main_reports_missing_file(self):
        status, output = self.run_main("/nonexistent/summary.json")
        self.assertEqual(status, 1)
        self.assertIn("No test summary", output)

    def test_report_with_only_listed_failures(self):
        known = {"RouteTests/testB()": None}
        lines, status = subject.report(SUMMARY, known, {"HistoryTests/testA()": None})
        self.assertEqual(status, subject.ONLY_LISTED_FAILURES)
        self.assertIn("Known upstream failures (1):", lines)
        self.assertIn("Upstream-flaky tests that failed (1):", lines)
        self.assertFalse(any(line.startswith("New failures") for line in lines))

    def test_report_with_a_new_failure(self):
        lines, status = subject.report(SUMMARY, {"RouteTests/testB()": None}, {})
        self.assertEqual(status, 1)
        self.assertIn("New failures (1):", lines)
        self.assertIn("  HistoryTests/testA(): Crash: Client: Fatal error: Index out of range", lines)

    def test_report_names_known_failures_that_did_not_fail(self):
        summary = {"result": "Passed", "testFailures": []}
        lines, status = subject.report(summary, {"RouteTests/testB()": None}, {})
        self.assertEqual(status, 0)
        self.assertTrue(lines[-1].endswith(": RouteTests/testB()"))

    def test_report_of_a_partial_run_does_not_name_known_failures_that_did_not_fail(self):
        summary = {"result": "Passed", "testFailures": []}
        lines, status = subject.report(summary, {"RouteTests/testB()": None}, {}, partial=True)
        self.assertEqual(status, 0)
        self.assertFalse([line for line in lines if "RouteTests/testB()" in line])

    def test_main_with_lists(self):
        status, output = self.run_main(self.summary, "--known", self.known, "--flaky", self.flaky)
        self.assertEqual(status, 1)
        self.assertIn("Known upstream failures (1):", output)

        self.flaky.write_text(entry("HistoryTests/testA()"))
        status, _ = self.run_main(self.summary, "--known", self.known, "--flaky", self.flaky)
        self.assertEqual(status, subject.ONLY_LISTED_FAILURES)

    def test_main_with_missing_list(self):
        status, output = self.run_main(self.summary, "--known", self.folder / "none.txt", "--flaky", self.flaky)
        self.assertEqual(status, 1)
        self.assertIn("No test list", output)

    def test_main_prints_malformed_list_entries(self):
        self.known.write_text("RouteTests/testB()  old format\n")
        _, output = self.run_main(self.summary, "--known", self.known, "--flaky", self.flaky)
        self.assertIn("expected 5 fields", output)

    def test_rerun_tests_lists_new_failures_without_parentheses(self):
        self.assertEqual(subject.rerun_tests(SUMMARY, {"RouteTests/testB()": None}), ["HistoryTests/testA"])
        self.assertEqual(subject.rerun_tests(SUMMARY, {}, {"RouteTests/testB()": None}), ["HistoryTests/testA"])
        self.assertEqual(subject.rerun_tests(SUMMARY, {}), ["HistoryTests/testA", "RouteTests/testB"])

    def test_rerun_tests_is_empty_for_too_many_or_unnamed_failures(self):
        many = {"testFailures": [{"testIdentifierString": f"Tests/test{index}()"}
                                 for index in range(subject.MAX_RERUN + 1)]}
        self.assertEqual(subject.rerun_tests(many, {}), [])
        unnamed = {"testFailures": [{"testIdentifierString": "Tests/testA()"}, {"testName": "Client crashed"}]}
        self.assertEqual(subject.rerun_tests(unnamed, {}), [])

    def test_retried_passes_come_from_the_log(self):
        self.assertEqual(subject.retried_passes(LOG), ["HistoryTests/testRetried()", "TabManagerTests/testLazy()"])
        self.assertEqual(subject.retried_passes(""), [])

    def test_a_retry_that_skips_itself_is_not_a_pass(self):
        log = ("Test Case '-[ClientTests.TestHistory testRandomThreading]' failed (0.2 seconds).\n"
               "Test Case '-[ClientTests.TestHistory testRandomThreading]' skipped (0.001 seconds).\n")
        self.assertEqual(subject.retried_passes(log), [])

    def test_a_retry_that_skips_itself_is_a_retried_skip(self):
        log = ("Test Case '-[ClientTests.TestHistory testRandomThreading]' failed (0.2 seconds).\n"
               "Test Case '-[ClientTests.TestHistory testRandomThreading]' skipped (0.001 seconds).\n"
               "Test Case '-[ClientTests.TestHistory testSkipped]' skipped (0.001 seconds).\n")
        self.assertEqual(subject.retried_skips(log), ["TestHistory/testRandomThreading()"])
        self.assertEqual(subject.retried_skips(LOG), [])

    def test_flagged_lines_name_what_the_retry_did(self):
        log = LOG + ("Test Case '-[XCUITests.TotusTrafficScenarioTests test8Profiles]' failed (130.0 seconds).\n"
                     "Test Case '-[XCUITests.TotusTrafficScenarioTests test8Profiles]' skipped (0.5 seconds).\n")
        self.assertEqual(subject.flagged_lines(log), [
            f"HistoryTests/testRetried()\t{subject.RETRY_PASS}\n",
            f"TabManagerTests/testLazy()\t{subject.RETRY_PASS}\n",
            f"TotusTrafficScenarioTests/test8Profiles()\t{subject.RETRY_SKIP}\n",
        ])

    def test_rerun_outcomes_are_the_last_result_of_each_test(self):
        log = LOG + "Test Case '-[ClientTests.TestHistory testRandomThreading]' skipped (0.001 seconds).\n"
        self.assertEqual(
            subject.rerun_outcomes(log, ["TabManagerTests/testLazy", "RouteTests/testB",
                                         "TestHistory/testRandomThreading", "HistoryTests/testRetried",
                                         "Missing/testNone"]),
            {"TabManagerTests/testLazy": "passed", "RouteTests/testB": "failed",
             "TestHistory/testRandomThreading": "skipped", "HistoryTests/testRetried": "passed",
             "Missing/testNone": None})

    def test_main_reran_flags_tests_that_passed_or_skipped_on_their_own(self):
        reran, log, flagged = self.folder / "rerun.txt", self.folder / "rerun.log", self.folder / "flagged.txt"
        reran.write_text("TabManagerTests/testLazy\nTestHistory/testRandomThreading\n")
        log.write_text("Test Case '-[ClientTests.TabManagerTests testLazy]' passed (0.3 seconds).\n"
                       "Test Case '-[ClientTests.TestHistory testRandomThreading]' skipped (0.001 seconds).\n")
        flagged.write_text(f"A/testB()\t{subject.RETRY_PASS}\n")

        status, output = self.run_main(self.folder / "none.json", "--reran", reran, "--log", log,
                                       "--flagged", flagged)

        self.assertEqual(status, 0)
        self.assertIn("TestHistory/testRandomThreading: skipped when run on its own", output)
        self.assertEqual(flagged.read_text(),
                         f"A/testB()\t{subject.RETRY_PASS}\n"
                         "TabManagerTests/testLazy()\tfailed in the full run, passed when run on its own\n"
                         "TestHistory/testRandomThreading()\tfailed in the full run, skipped when run on its own\n")

    def test_main_reran_fails_when_a_test_failed_or_did_not_run(self):
        reran, log, flagged = self.folder / "rerun.txt", self.folder / "rerun.log", self.folder / "flagged.txt"
        reran.write_text("RouteTests/testB\nMissing/testNone\n")
        log.write_text(LOG)

        status, output = self.run_main(self.summary, "--reran", reran, "--log", log, "--flagged", flagged)

        self.assertEqual(status, 1)
        self.assertIn("totalTestCount 3", output)
        self.assertIn("Missing/testNone: did not run when run on its own", output)
        self.assertEqual(flagged.read_text(), "")

    def test_main_writes_rerun_flagged_and_markdown(self):
        log = self.folder / "test.log"
        log.write_text(LOG)
        rerun, flagged, summary_md = self.folder / "rerun.txt", self.folder / "flagged.txt", self.folder / "s.md"

        status, _ = self.run_main(self.summary, "--known", self.known, "--flaky", self.flaky, "--log", log,
                                  "--rerun", rerun, "--flagged", flagged, "--markdown", summary_md)

        self.assertEqual(status, 1)
        self.assertEqual(rerun.read_text(), "HistoryTests/testA\n")
        self.assertEqual(flagged.read_text(), f"HistoryTests/testRetried()\t{subject.RETRY_PASS}\n"
                                              f"TabManagerTests/testLazy()\t{subject.RETRY_PASS}\n")
        text = summary_md.read_text()
        self.assertIn("**New failures: 1**", text)
        self.assertIn("- `RouteTests/testB()`: XCTAssertEqual failed", text)

    def test_main_without_lists_writes_flagged(self):
        log = self.folder / "ui-test.log"
        log.write_text("Test Case '-[XCUITests.TrafficTests test1Browse]' failed (60.0 seconds).\n"
                       "Test Case '-[XCUITests.TrafficTests test1Browse]' passed (40.0 seconds).\n")
        flagged = self.folder / "flagged-ui.txt"

        status, output = self.run_main(self.summary, "--log", log, "--flagged", flagged)

        self.assertEqual(status, 0)
        self.assertIn("totalTestCount 3", output)
        self.assertEqual(flagged.read_text(), f"TrafficTests/test1Browse()\t{subject.RETRY_PASS}\n")

    def test_main_without_lists_flags_a_retry_that_skipped_itself(self):
        log = self.folder / "ui-test.log"
        log.write_text("Test Case '-[XCUITests.TotusTrafficScenarioTests test8Profiles]' failed (130.0 seconds).\n"
                       "Test Case '-[XCUITests.TotusTrafficScenarioTests test8Profiles]' skipped (0.5 seconds).\n"
                       "** TEST EXECUTE SUCCEEDED **\n")
        flagged = self.folder / "flagged-ui.txt"

        status, _ = self.run_main(self.summary, "--log", log, "--flagged", flagged)

        self.assertEqual(status, 0)
        self.assertEqual(flagged.read_text(), f"TotusTrafficScenarioTests/test8Profiles()\t{subject.RETRY_SKIP}\n")

    def test_run_counts_cover_tests_that_ran_more_than_once(self):
        self.assertEqual(subject.run_counts(LOG), {"HistoryTests/testRetried": (1, 1), "RouteTests/testB": (0, 2),
                                                   "TabManagerTests/testLazy": (1, 1)})

    def test_main_prints_counts(self):
        log = self.folder / "test.log"
        log.write_text(LOG)

        status, output = self.run_main(self.summary, "--log", log, "--counts")

        self.assertEqual(status, 0)
        self.assertIn("  RouteTests/testB(): 0 passed, 2 failed\n", output)
        self.assertNotIn("OtherTests", output)

    def test_counts_need_a_log_and_no_lists(self):
        with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()), \
                unittest.mock.patch("sys.stderr", io.StringIO()):
            subject.main(["test_summary.py", str(self.summary), "--counts"])

    def test_lists_require_each_other(self):
        with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()), \
                unittest.mock.patch("sys.stderr", io.StringIO()):
            subject.main(["test_summary.py", str(self.summary), "--known", str(self.known)])

    def test_reran_needs_log_and_flagged(self):
        with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()), \
                unittest.mock.patch("sys.stderr", io.StringIO()):
            subject.main(["test_summary.py", str(self.summary), "--reran", str(self.known)])


if __name__ == "__main__":
    unittest.main()
