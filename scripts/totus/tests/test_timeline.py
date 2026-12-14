# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import timeline as subject  # noqa: E402

LOG = """
Test Suite 'ClientTests.xctest' started at 2026-12-10 12:00:00.000.
TotusTimeline: 1000.000 start -[ClientTests.TranslationsMiddlewareTests test_a]
TotusTimeline: 1000.200 stall 900ms
TotusTimeline: 1001.500 end -[ClientTests.TranslationsMiddlewareTests test_a]
TotusTimeline: 1001.600 start -[ClientTests.TranslationsSchemeHandlerTests test_start_validModelsRequest]
TotusTimeline: 1001.700 stall 1400ms
Test Case '-[ClientTests.TranslationsSchemeHandlerTests test_start_validModelsRequest]' failed (1.1 seconds).
TotusTimeline: 1002.700 end -[ClientTests.TranslationsSchemeHandlerTests test_start_validModelsRequest]
Test Suite 'TranslationsSchemeHandlerTests' failed at 2026-12-10 12:00:02.800.
	 Executed 4 tests, with 1 failure (0 unexpected) in 1.204 (1.210) seconds
TotusTimeline: 1002.750 stall 600ms
TotusTimeline: 1010.000 start -[ClientTests.TranslationsSchemeHandlerTests test_start_validModelsRequest]
TotusTimeline: 1010.100 end -[ClientTests.TranslationsSchemeHandlerTests test_start_validModelsRequest]
TotusTimeline: 1020.000 start -[ClientTests.TabTests testCrash]
Common/AppContainer.swift:33: Fatal error: No definition registered for type: Client.DocumentLogger
2026-12-10 21:51:43.06 Client[16116:555250] Common/AppContainer.swift:33: Fatal error: No definition registered for type: Client.DocumentLogger
"""


class TimelineTests(unittest.TestCase):
    def test_readEvents_pairsStartsWithEndsAndKeepsRetries(self):
        runs, stalls = subject.read_events(LOG)
        self.assertEqual(runs, [
            ("TranslationsMiddlewareTests/test_a", 1000.0, 1001.5),
            ("TranslationsSchemeHandlerTests/test_start_validModelsRequest", 1001.6, 1002.7),
            ("TranslationsSchemeHandlerTests/test_start_validModelsRequest", 1010.0, 1010.1),
            ("TabTests/testCrash", 1020.0, None),
        ])
        self.assertEqual(stalls, [(1000.2, 900), (1001.7, 1400), (1002.75, 600)])

    def test_runningAt_namesTheTestOrTheOneBefore(self):
        runs, _ = subject.read_events(LOG)
        self.assertEqual(subject.running_at(runs, 1000.2), "TranslationsMiddlewareTests/test_a")
        self.assertEqual(subject.running_at(runs, 1002.75),
                         "after TranslationsSchemeHandlerTests/test_start_validModelsRequest")
        self.assertEqual(subject.running_at(runs, 999), "before the first test")
        self.assertEqual(subject.running_at(runs, 5000), "TabTests/testCrash")

    def test_report_listsTheStallsAroundEachRunOfATest(self):
        lines = subject.report(LOG, ["TranslationsSchemeHandlerTests/test_start_validModelsRequest"], window=2)
        self.assertEqual(lines[:7], [
            "TranslationsSchemeHandlerTests/test_start_validModelsRequest",
            "  run 1: 00:16:41.600, 1.10 s",
            "    stall 900 ms at 00:16:40.200, in TranslationsMiddlewareTests/test_a",
            "    stall 1400 ms at 00:16:41.700, in TranslationsSchemeHandlerTests/test_start_validModelsRequest",
            "  run 2: 00:16:50.000, 0.10 s",
            "    no stall",
            "Longest main-thread stalls (3 in all, 2.9 s in total):",
        ])
        self.assertEqual(lines[7], "  1400 ms at 00:16:41.700, in TranslationsSchemeHandlerTests/test_start_validModelsRequest")

    def test_report_namesTestsThatNeverStartedOrEnded(self):
        lines = subject.report(LOG, ["TabTests/testCrash", "TabTests/testMissing"], longest=0)
        self.assertEqual(lines, [
            "TabTests/testCrash",
            "  run 1: 00:17:00.000, did not end",
            "    no stall",
            "TabTests/testMissing",
            "  never started",
            "Longest main-thread stalls (3 in all, 2.9 s in total):",
            "Crash in TabTests/testCrash: Fatal error: No definition registered for type: Client.DocumentLogger",
        ])

    def test_report_namesTheTestRunningAtEachCrash(self):
        lines = subject.report(LOG, [], longest=0)
        self.assertEqual(lines[-1],
                         "Crash in TabTests/testCrash: Fatal error: No definition registered for type: Client.DocumentLogger")
        self.assertEqual(subject.crashes("Fatal error: boom"), [(None, "Fatal error: boom")])
        self.assertEqual(subject.report("TotusTimeline: 1.0 start -[A b]\nFatal error: boom", [], longest=0)[-1],
                         "Crash in A/b: Fatal error: boom")

    def test_runningAt_endsACutOffRunWhenTheNextTestStarts(self):
        log = "\n".join([
            "TotusTimeline: 100.000 start -[FxSuggestTelemetryTests testImpres2026-12-11 00:44:05.807388+0000 Client",
            "sionTelemetry]",
            "TotusTimeline: 101.000 stall 700ms",
            "ClieTotusTimeline: 102.000 end -[FxSuggestTelemetryTests testImpressionTelemetry]nt[78816:715330] x",
            "TotusTimeline: 103.000 start -[ClientTests.HistoryTests test_a]",
            "TotusTimeline: 103.500 stall 900ms",
            "TotusTimeline: 104.000 end -[ClientTests.HistoryTests test_a]",
            "TotusTimeline: 104.500 stall 800ms",
        ])
        runs, _ = subject.read_events(log)
        self.assertEqual(runs, [("FxSuggestTelemetryTests/testImpres2026", 100.0, None),
                                ("HistoryTests/test_a", 103.0, 104.0)])
        self.assertEqual(subject.running_at(runs, 101), "FxSuggestTelemetryTests/testImpres2026")
        self.assertEqual(subject.running_at(runs, 103.5), "HistoryTests/test_a")
        self.assertEqual(subject.running_at(runs, 104.5), "after HistoryTests/test_a")

    def test_report_summarizesTheNamedClasses(self):
        lines = subject.report(LOG, [], classes=["TranslationsSchemeHandlerTests", "TabTests", "HistoryTests"])
        self.assertEqual(lines[:6], [
            "TranslationsSchemeHandlerTests: failed, 4 tests, 1 failures, 1.2 s (xcodebuild)",
            "TabTests: no result from xcodebuild",
            "HistoryTests: no result from xcodebuild",
            "TranslationsSchemeHandlerTests: 2 runs in 1.2 s, 1 stalls of 1.4 s, longest 1400 ms",
            "TabTests: 1 runs in 0.0 s, 0 stalls of 0.0 s, longest 0 ms",
            "HistoryTests: never started",
        ])

    def test_report_listsTaskStallsBesideMainThreadStalls(self):
        log = "\n".join([
            "TotusTimeline: 100.000 start -[ClientTests.SummarizerMiddlewareTests test_a]",
            "TotusTimeline: 100.100 taskstall 1200ms",
            "TotusTimeline: 100.300 stall 600ms",
            "TotusTimeline: 102.000 end -[ClientTests.SummarizerMiddlewareTests test_a]",
            "TotusTimeline: 103.000 taskstall 700ms",
        ])
        lines = subject.report(log, ["SummarizerMiddlewareTests/test_a"], window=0, longest=1,
                               classes=["SummarizerMiddlewareTests"])
        self.assertEqual(subject.read_task_stalls(log), [(100.1, 1200), (103.0, 700)])
        self.assertEqual(lines, [
            "SummarizerMiddlewareTests: no result from xcodebuild",
            "SummarizerMiddlewareTests/test_a",
            "  run 1: 00:01:40.000, 2.00 s",
            "    task stall 1200 ms at 00:01:40.100, in SummarizerMiddlewareTests/test_a",
            "    stall 600 ms at 00:01:40.300, in SummarizerMiddlewareTests/test_a",
            "SummarizerMiddlewareTests: 1 runs in 2.0 s, 1 stalls of 0.6 s, longest 600 ms; "
            "1 task stalls of 1.2 s, longest 1200 ms",
            "Longest main-thread stalls (1 in all, 0.6 s in total):",
            "  600 ms at 00:01:40.300, in SummarizerMiddlewareTests/test_a",
            "Longest task stalls (2 in all, 1.9 s in total):",
            "  1200 ms at 00:01:40.100, in SummarizerMiddlewareTests/test_a",
            "Longest test runs and gaps between them (1 runs):",
            "  2.0 s from 00:01:40.000, SummarizerMiddlewareTests/test_a",
        ])

    def test_report_givesTheFailuresXcodebuildReportedForEachTest(self):
        failure = ("/Users/runner/work/Tests/TotusAdBlockerTests.swift:24: error: "
                   "-[ClientTests.TotusAdBlockerTests testAdBlockingIsAvailable] : XCTAssertTrue failed - not ready")
        log = "\n".join([
            "TotusTimeline: 100.000 start -[ClientTests.TotusAdBlockerTests testAdBlockingIsAvailable]",
            "2026-12-14 09:44:58.100 Client[1:2] x" + failure,
            failure,
            "/Users/runner/work/Tests/TabTests.swift:9: error: -[ClientTests.TabTests test_a] : XCTFail",
            "TotusTimeline: 138.100 end -[ClientTests.TotusAdBlockerTests testAdBlockingIsAvailable]",
        ])
        lines = subject.report(log, ["TotusAdBlockerTests/testAdBlockingIsAvailable", "TabTests/test_a"], longest=0)
        self.assertEqual(lines[:6], [
            "TotusAdBlockerTests/testAdBlockingIsAvailable",
            "  failed: TotusAdBlockerTests.swift:24: XCTAssertTrue failed - not ready",
            "  run 1: 00:01:40.000, 38.10 s",
            "    no stall",
            "TabTests/test_a",
            "  failed: TabTests.swift:9: XCTFail",
        ])

    def test_report_listsTheLongestTestRunsAndGapsBetweenThem(self):
        lines = subject.report(LOG, [], longest=3)
        start = lines.index("Longest test runs and gaps between them (4 runs):")
        self.assertEqual(lines[start + 1:start + 4], [
            "  9.9 s from 00:16:50.100, between TranslationsSchemeHandlerTests/test_start_validModelsRequest and "
            "TabTests/testCrash",
            "  7.3 s from 00:16:42.700, between TranslationsSchemeHandlerTests/test_start_validModelsRequest and "
            "TranslationsSchemeHandlerTests/test_start_validModelsRequest",
            "  1.5 s from 00:16:40.000, TranslationsMiddlewareTests/test_a",
        ])
        cut_off = [("A/a", 0.0, None), ("A/b", 5.0, 6.0)]
        self.assertEqual(subject.longest_spans(cut_off, 5), [(5.0, "A/a", 0.0), (1.0, "A/b", 5.0)])

    def test_report_givesTheStepsOfEachRunAndOfTheLongestRuns(self):
        log = ("TotusTimeline: 1000.000 start -[ClientTests.TotusDataScopeTests test_cookies]\n"
               "TotusTimeline: 1000.500 step set the cookie\n"
               "TotusTimeline: 1968.000 step cleared the cookies\n"
               "TotusTimeline: 1968.100 end -[ClientTests.TotusDataScopeTests test_cookies]\n"
               "TotusTimeline: 1968.200 start -[ClientTests.TabTests test_a]\n"
               "TotusTimeline: 1968.300 step in TabTests\n"
               "TotusTimeline: 1968.400 start -[ClientTests.TabTests test_b]\n"
               "TotusTimeline: 1968.500 step in the next test\n")
        lines = subject.report(log, ["TotusDataScopeTests/test_cookies", "TabTests/test_a"], longest=1)
        self.assertEqual(lines[:9], [
            "TotusDataScopeTests/test_cookies",
            "  run 1: 00:16:40.000, 968.10 s",
            "    step after 0.5 s: set the cookie",
            "    step after 967.5 s: cleared the cookies",
            "    no stall",
            "TabTests/test_a",
            "  run 1: 00:32:48.200, did not end",
            "    step after 0.1 s: in TabTests",
            "    no stall",
        ])
        start = lines.index("Longest test runs and gaps between them (3 runs):")
        self.assertEqual(lines[start + 1:], [
            "  968.1 s from 00:16:40.000, TotusDataScopeTests/test_cookies",
            "    step after 0.5 s: set the cookie",
            "    step after 967.5 s: cleared the cookies",
        ])

    def test_longRun_givesTheLongestRunOfAtLeastTheSecondsInUTC(self):
        runs = [("A/a", 1000.0, 1100.0), ("A/b", 1100.5, None), ("A/c", 1400.0, 1401.0)]
        self.assertEqual(subject.long_run(runs, 120),
                         "1100.500 1970-01-01T00:18:20.500 1970-01-01T00:23:20.000 299.5 A/b")
        self.assertIsNone(subject.long_run(runs, 300))
        self.assertIsNone(subject.long_run([], 1))

    def test_main_withLongRun_printsOnlyTheLongestRun(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory, "test.log")
            log.write_text(LOG, encoding="utf-8")
            printed = []
            for seconds in ["1.4", "2"]:
                output = io.StringIO()
                with redirect_stdout(output):
                    self.assertEqual(subject.main([str(log), "--long-run", seconds]), 0)
                printed.append(output.getvalue())
        self.assertEqual(printed, [
            "1000.000 1970-01-01T00:16:40.000 1970-01-01T00:16:41.500 1.5 TranslationsMiddlewareTests/test_a\n", ""])

    def test_report_withoutATimeline_saysSo(self):
        self.assertEqual(subject.report("Test Suite started", ["A/b"]), ["No timeline in the log."])

    def test_report_withoutATimeline_stillGivesXcodebuildsClassResults(self):
        log = ("Test Suite 'HistoryDeletionUtilityTests' passed at 2026-12-10 12:00:02.800.\n"
               "\t Executed 12 tests, with 0 failures (0 unexpected) in 7.599 (7.810) seconds\n")
        self.assertEqual(subject.report(log, [], classes=["HistoryDeletionUtilityTests"]), [
            "HistoryDeletionUtilityTests: passed, 12 tests, 0 failures, 7.6 s (xcodebuild)",
            "No timeline in the log.",
        ])

    def test_main_readsTheTestsFromRerunAndFlaggedFiles(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory, "test.log")
            log.write_text(LOG, encoding="utf-8")
            rerun = Path(directory, "rerun.txt")
            rerun.write_text("TabTests/testCrash\n", encoding="utf-8")
            flagged = Path(directory, "flagged.txt")
            flagged.write_text("TabTests/testCrash()\tfailed, then passed\nTranslationsMiddlewareTests/test_a()\tx\n",
                               encoding="utf-8")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main([str(log), str(rerun), str(flagged), str(Path(directory, "missing.txt"))])
        self.assertEqual(status, 0)
        printed = output.getvalue().splitlines()
        self.assertEqual([line for line in printed if not line.startswith(" ")],
                         ["TabTests/testCrash", "TranslationsMiddlewareTests/test_a",
                          "Longest main-thread stalls (3 in all, 2.9 s in total):",
                          "Longest test runs and gaps between them (4 runs):",
                          "Crash in TabTests/testCrash: Fatal error: No definition registered for type: Client.DocumentLogger"])


if __name__ == "__main__":
    unittest.main()
