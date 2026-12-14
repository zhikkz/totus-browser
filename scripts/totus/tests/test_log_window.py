# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import re
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import log_window as subject  # noqa: E402

COMPACT_LOG = """Timestamp               Ty Process[PID:TID]
2026-12-14 03:16:59.990 Df Client[901:a1] [com.apple.WebKit:Loading] WebPageProxy::constructor:
2026-12-14 03:17:00.100 Df Client[901:a1] [com.apple.WebKit:Loading] WebPageProxy::loadRequest:
2026-12-14 03:17:01.500 E  com.apple.WebKit.WebContent[902:b1] [com.apple.WebKit:Process] WebProcess::didClose
    a continued line
2026-12-14 03:17:30.000 Df Client[901:a1] [com.apple.WebKit:Loading] WebPageProxy::didCommitLoadForFrame:
2026-12-14 03:19:00.000 Df Client[901:a1] [com.apple.WebKit:Loading] WebPageProxy::loadRequest:
"""

APP_LOG = """2026-12-13 23:59:59.500 DEBUG [tabs] TabManagerImplementation.swift - restoring tabs
2026-12-14 00:00:00.250 INFO [webview] Tab.swift - creating the web view
2026-12-14 00:00:02.000 \x1b[38;5;178mWARNING\x1b[0m [webview] BrowserViewController.swift - navigation failed
"""


def run(lines, start, seconds, pattern=None):
    return list(subject.window(io.StringIO(lines), subject.parse_time(start), seconds,
                               re.compile(pattern) if pattern else None))


class LogWindowTests(unittest.TestCase):
    def test_parse_time_reads_the_date_and_time_with_or_without_a_fraction(self):
        self.assertEqual(subject.parse_time("2026-12-14 03:17:11.624 Df Client"),
                         datetime(2026, 12, 14, 3, 17, 11, 624000))
        self.assertEqual(subject.parse_time("2026-12-14T03:17:11"), datetime(2026, 12, 14, 3, 17, 11))
        self.assertIsNone(subject.parse_time("Timestamp               Ty Process"))
        self.assertIsNone(subject.parse_time("03:17:11.624 127.0.0.1"))

    def test_window_keeps_the_entries_from_start_for_the_seconds(self):
        lines = run(COMPACT_LOG, "2026-12-14 03:17:00.000", 60)

        self.assertEqual([line.split(" ")[1] for line in lines if line[0].isdigit()],
                         ["03:17:00.100", "03:17:01.500", "03:17:30.000"])
        self.assertIn("    a continued line", lines)

    def test_window_filters_lines_with_the_pattern(self):
        lines = run(COMPACT_LOG, "2026-12-14 03:17:00", 100, r"WebPageProxy::(loadRequest|didCommit)")

        self.assertEqual(len(lines), 2)
        self.assertTrue(lines[0].endswith("WebPageProxy::loadRequest:"))
        self.assertTrue(lines[1].endswith("WebPageProxy::didCommitLoadForFrame:"))

    def test_window_crosses_midnight(self):
        lines = run(APP_LOG, "2026-12-13 23:59:59.900", 5, r"\[(tabs|webview)\]")

        self.assertEqual(len(lines), 2)
        self.assertIn("creating the web view", lines[0])
        self.assertIn("navigation failed", lines[1])

    def test_main_prints_at_most_max_lines_and_says_how_many_are_left_out(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "webkit.log"
            path.write_text(COMPACT_LOG, encoding="utf-8")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main([str(path), "2026-12-14 03:16:00", "300", "--grep", "WebPageProxy", "--max", "2"])

        self.assertEqual(status, 0)
        printed = output.getvalue().splitlines()
        self.assertEqual(len(printed), 3)
        self.assertTrue(printed[0].endswith("WebPageProxy::constructor:"))
        self.assertEqual(printed[2], "... 2 more line(s) in the window")

    def test_main_starts_the_window_lead_seconds_before_start(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "webkit.log"
            path.write_text(COMPACT_LOG, encoding="utf-8")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main([str(path), "2026-12-14 03:17:01.000", "29", "--lead", "1"])

        self.assertEqual(status, 0)
        printed = output.getvalue().splitlines()
        self.assertEqual([line.split(" ")[1] for line in printed if line[0].isdigit()],
                         ["03:17:00.100", "03:17:01.500", "03:17:30.000"])

    def test_main_rejects_a_start_without_a_date(self):
        errors = io.StringIO()
        with redirect_stderr(errors):
            status = subject.main(["unused.log", "03:17:11.624", "60"])

        self.assertEqual(status, 2)
        self.assertIn("START is not", errors.getvalue())


if __name__ == "__main__":
    unittest.main()
