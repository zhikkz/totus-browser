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

import test_lists as subject  # noqa: E402

COMMIT = "a" * 40
RUN = "https://github.com/owner/repo/actions/runs/123"


class TestListsTests(unittest.TestCase):
    def test_parse_reads_all_fields(self):
        entries, problems = subject.parse(
            f"# comment\n\nA/testB() | {COMMIT} | {RUN}, {RUN}4 | 2026-12-08 | slow runner\n")
        self.assertEqual(problems, [])
        self.assertEqual(entries["A/testB()"], subject.Entry("A/testB()", COMMIT, (RUN, RUN + "4"), "2026-12-08",
                                                              "slow runner"))

    def test_parse_reports_malformed_entries(self):
        _, problems = subject.parse(
            "A/testB()  reason only\n"
            f"A/testC | {COMMIT[:7]} | run 1 | 8.12.2026 | reason\n"
            f"A/testD() | {COMMIT} | {RUN} | 2026-12-08 | x\nA/testD() | {COMMIT} | {RUN} | 2026-12-08 | x\n")
        text = "\n".join(problems)
        self.assertIn("line 1: expected 5 fields", text)
        for what in ("test", "full commit SHA", "control run link", "date"):
            self.assertIn(f"line 2: missing or malformed {what}", text)
        self.assertIn("line 4: A/testD() is listed twice", text)

    def test_parse_fixed(self):
        entries, problems = subject.parse_fixed(f"A/testB() | {COMMIT} | fixed the wait\nA/testC() | abc | x\n")
        self.assertEqual(entries, {"A/testB()": COMMIT})
        self.assertEqual(len(problems), 1)

    def test_check_finds_tests_in_two_lists(self):
        with tempfile.TemporaryDirectory() as folder:
            known, flaky, fixed = (Path(folder) / name for name in ("known.txt", "flaky.txt", "fixed.txt"))
            line = f"A/testB() | {COMMIT} | {RUN} | 2026-12-08 | reason\n"
            known.write_text(line)
            flaky.write_text(line)
            fixed.write_text(f"A/testB() | {COMMIT} | fixed\n")
            problems = subject.check(known, flaky, fixed)
        self.assertIn("A/testB() is in both known.txt and flaky.txt", problems)
        self.assertIn("A/testB() is fixed but still listed as an upstream failure", problems)

    def test_repository_lists_are_valid(self):
        with redirect_stdout(io.StringIO()) as output:
            status = subject.main(["test_lists.py", "check"])
        self.assertEqual(status, 0, output.getvalue())
        self.assertTrue(subject.load(subject.KNOWN)[0])

    def test_names_for_the_baseline_workflow(self):
        with redirect_stdout(io.StringIO()) as output:
            subject.main(["test_lists.py", "names"])
        names = output.getvalue().split()
        self.assertIn("HistoryDeletionUtilityTests/testDeletingAllItemsInHistoryUsingLastSevenDays", names)
        self.assertTrue(all("(" not in name for name in names))


if __name__ == "__main__":
    unittest.main()
