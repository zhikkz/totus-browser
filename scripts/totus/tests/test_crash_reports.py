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

import crash_reports as subject  # noqa: E402

HEADER = {"app_name": "Client", "timestamp": "2026-12-14 11:00:29.43 +0000", "bug_type": "309"}
BODY = {
    "procName": "Client",
    "exception": {"type": "EXC_BREAKPOINT", "signal": "SIGTRAP"},
    "asi": {"libswiftCore.dylib": ["Common/AppContainer.swift:33: Fatal error: No definition registered"]},
    "faultingThread": 1,
    "usedImages": [{"name": "libswiftCore.dylib"}, {"name": "Client.debug.dylib"}],
    "threads": [
        {"id": 1, "frames": [{"imageIndex": 0, "imageOffset": 16, "symbol": "other"}]},
        {"id": 2, "triggered": True, "queue": "com.apple.main-thread", "frames": [
            {"imageIndex": 0, "imageOffset": 32, "symbol": "_assertionFailure"},
            {"imageIndex": 1, "imageOffset": 255, "symbol": "AppContainer.resolve()", "sourceFile": "AppContainer.swift",
             "sourceLine": 33},
            {"imageIndex": 1, "imageOffset": 4096},
            {"imageIndex": 7, "imageOffset": 1},
        ]},
    ],
}


def report(header=HEADER, body=BODY):
    return json.dumps(header) + "\n" + json.dumps(body)


class CrashReportsTests(unittest.TestCase):
    def test_describe_givesTheExceptionTheMessagesAndTheCrashedThread(self):
        self.assertEqual(subject.describe(HEADER, BODY), [
            "Client crashed at 2026-12-14 11:00:29.43 +0000",
            "  EXC_BREAKPOINT SIGTRAP",
            "  Common/AppContainer.swift:33: Fatal error: No definition registered",
            "  Crashed thread (com.apple.main-thread):",
            "    libswiftCore.dylib: _assertionFailure",
            "    Client.debug.dylib: AppContainer.resolve() (AppContainer.swift:33)",
            "    Client.debug.dylib: +0x1000",
            "    ?: +0x1",
        ])

    def test_describe_findsTheTriggeredThreadAndCutsLongStacks(self):
        body = dict(BODY, faultingThread=None)
        lines = subject.describe(HEADER, body, frames=1)
        self.assertEqual(lines[-3:], ["  Crashed thread (com.apple.main-thread):",
                                      "    libswiftCore.dylib: _assertionFailure", "    ... 3 more frames"])
        self.assertEqual(subject.describe({}, {"threads": []})[-1], "  No thread is marked as the one that crashed")

    def test_main_printsTheReportsOfTheProcess(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / "Client-2026-12-14-110029.ips").write_text(report())
            (folder / "XCTestAgent-2026-12-14-110100.ips").write_text(
                report(dict(HEADER, app_name="XCTestAgent"), dict(BODY, procName="XCTestAgent")))
            (folder / "Client-2026-12-14-120000.ips").write_text("{not json")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main([directory, "--frames", "1"])
            missing = io.StringIO()
            with redirect_stdout(missing):
                subject.main([str(folder / "none")])

        printed = output.getvalue().splitlines()
        self.assertEqual(status, 0)
        self.assertEqual(printed[0], "--- Client-2026-12-14-110029.ips")
        self.assertIn("    libswiftCore.dylib: _assertionFailure", printed)
        self.assertTrue(printed[-1].startswith("Client-2026-12-14-120000.ips: not readable"))
        self.assertNotIn("XCTestAgent", output.getvalue())
        self.assertEqual(missing.getvalue().strip(), f"No crash reports of Client in {folder / 'none'}")


if __name__ == "__main__":
    unittest.main()
