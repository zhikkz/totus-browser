# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import leak_trace as subject  # noqa: E402

TESTKIT = Path(__file__).resolve().parents[3] / "BrowserKit/Sources/TestKit/XCTestExtension.swift"


class LeakTraceTests(unittest.TestCase):
    def test_patch_replacesTestKitsLeakCheck(self):
        source = TESTKIT.read_text()

        patched = subject.patch(source, 90)

        self.assertIsNotNone(patched, "TestKit's leak check changed: update ORIGINAL")
        self.assertNotIn(subject.ORIGINAL, patched)
        self.assertIn("Thread.sleep(forTimeInterval: 90)", patched)
        self.assertIn("the main thread waited 90 s", patched)
        self.assertNotIn("__HOLD__", patched)
        self.assertEqual(patched.count("func trackForMemoryLeaks"), source.count("func trackForMemoryLeaks"))
        self.assertEqual(patched.count("import QuartzCore\nimport XCTest\n"), 1)
        self.assertIn("TotusLeakTrace.install()", patched)
        self.assertIn("CATransaction.flush()", patched)
        self.assertIn("first layer tree after \\(", patched)
        self.assertEqual(patched.count("enum TotusLeakTrace"), 1)
        self.assertNotIn("\\\\(", patched, "Swift interpolations keep one backslash")

    def test_patch_withoutTheXCTestImport_isNone(self):
        source = TESTKIT.read_text().replace(subject.IMPORT, "")

        self.assertIsNone(subject.patch(source, 90))

    def test_patch_ofAnUnknownLeakCheck_isNone(self):
        self.assertIsNone(subject.patch("func trackForMemoryLeaks() {}", 90))
        self.assertIsNone(subject.patch(subject.patch(TESTKIT.read_text(), 90), 90), "It patches only once")

    def test_parse_readsTheLoggedLine(self):
        line = ("2026-12-12 12:35:03.47 Client[28859:99551] TotusLeakTrace: pid=28859 address=0x10abe4000 "
                "test=-[ClientTests.TabWebViewTests testAddPullRefresh]")

        self.assertEqual(subject.parse(line),
                         ("28859", "0x10abe4000", "-[ClientTests.TabWebViewTests testAddPullRefresh]"))
        self.assertIsNone(subject.parse("TotusLeakTrace: after the main thread waited 120 s"))

    def test_firstCommitSummary_givesTheDelaysAndThoseNearTheTestsSleep(self):
        lines = [f"Client[1:2] TotusLeakTrace: first layer tree after {delay} ms"
                 for delay in (400, 950, 1020, 500, 1300)] + ["TotusLeakTrace: pid=1 address=0x1 test=t"]

        self.assertEqual(subject.first_commit_summary(lines),
                         "First layer tree of 5 web views: median 950 ms, 90th percentile 1300 ms, longest 1300 ms; "
                         "2 between 900 and 1100 ms")
        self.assertEqual(subject.first_commit_summary(["nothing"]), "No first layer tree delays logged")

    def test_newWebViewSummary_countsWebViewsByPrewarmedProcess(self):
        line = ("Client[1:2] TotusLeakTrace: new web view; web content processes 2, without prewarmed 1, "
                "without prewarmed and cached 1; prewarmed {}")
        lines = [line.format(state) for state in ("yes", "no", "yes", "?")]
        lines.append("TotusLeakTrace: at the first leak check, web content processes 1, without prewarmed 1, "
                     "without prewarmed and cached 1; prewarmed no")

        self.assertEqual(subject.new_web_view_summary(lines),
                         "4 new web views; a prewarmed web process when created: ? 1, no 1, yes 2")
        self.assertEqual(subject.new_web_view_summary(["nothing"]), "No new web views logged")

    def test_main_patchesTheFileAndFailsOnASecondRun(self):
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "XCTestExtension.swift"
            file.write_text(TESTKIT.read_text())

            self.assertEqual(subject.main(["patch", str(file), "--hold", "60"]), 0)
            self.assertIn("forTimeInterval: 60", file.read_text())
            self.assertEqual(subject.main(["patch", str(file)]), 1)


if __name__ == "__main__":
    unittest.main()
