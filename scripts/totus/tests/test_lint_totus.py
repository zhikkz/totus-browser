# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import lint_totus as subject  # noqa: E402

ROOT = "/repo"
DIFF = """diff --git a/A.swift b/A.swift
--- a/A.swift
+++ b/A.swift
@@ -3,0 +4,2 @@ func a() {
+#if TOTUS
+#endif
@@ -10 +12 @@ func b() {
-let x = 1
+let x = 2
diff --git a/Gone.swift b/Gone.swift
--- a/Gone.swift
+++ /dev/null
@@ -1,2 +0,0 @@
-let y = 1
-let z = 2
"""


def violation(file, line, rule="line_length", severity="Warning", reason="Line should be 125 characters or less"):
    return {"file": f"{ROOT}/{file}", "line": line, "rule_id": rule, "severity": severity, "reason": reason}


class ChangedFilesTests(unittest.TestCase):
    def test_maps_files_to_their_upstream_paths(self):
        status = "A\tNew.swift\nM\tA.swift\nR087\tOld.swift\tMoved.swift\nM\tREADME.md\nA\tnotes.txt\n"
        self.assertEqual(
            subject.changed_files(status),
            {"New.swift": None, "A.swift": "A.swift", "Moved.swift": "Old.swift"},
        )


class AddedLinesTests(unittest.TestCase):
    def test_reads_the_lines_each_hunk_adds(self):
        self.assertEqual(subject.added_lines(DIFF), {"A.swift": {4, 5, 12}})


class SelectTests(unittest.TestCase):
    def setUp(self):
        self.files = {"A.swift": "A.swift", "New.swift": None}
        self.added = {"A.swift": {4, 5, 12}}
        self.lines = {("A.swift", 20): "    func long() {", ("A.swift", 30): "        let veryLong = 1"}

    def select(self, violations, upstream):
        return [
            (path, item["line"], item["rule_id"])
            for path, item in subject.select(
                violations, ROOT, self.files, self.added, upstream, lambda path, line: self.lines[(path, line)]
            )
        ]

    def test_keeps_violations_in_new_files_and_on_added_lines(self):
        violations = [violation("New.swift", 3), violation("A.swift", 12), violation("Other.swift", 1)]
        self.assertEqual(self.select(violations, {}), [("A.swift", 12, "line_length"), ("New.swift", 3, "line_length")])

    def test_skips_what_upstream_already_reports_on_the_same_line(self):
        violations = [violation("A.swift", 30)]
        self.assertEqual(self.select(violations, {("line_length", "let veryLong = 1"): [1]}), [])

    def test_keeps_a_body_length_violation_that_totus_causes_elsewhere(self):
        violations = [violation("A.swift", 20, rule="function_body_length", severity="Error")]
        self.assertEqual(self.select(violations, {}), [("A.swift", 20, "function_body_length")])

    def test_keeps_a_violation_that_totus_makes_worse(self):
        violations = [violation("A.swift", 20, rule="function_body_length", severity="Error")]
        upstream = {("function_body_length", "func long() {"): [1]}
        self.assertEqual(self.select(violations, upstream), [("A.swift", 20, "function_body_length")])

    def test_matches_each_upstream_report_once(self):
        self.lines[("A.swift", 31)] = "        let veryLong = 1"
        violations = [violation("A.swift", 30), violation("A.swift", 31)]
        upstream = {("line_length", "let veryLong = 1"): [1]}
        self.assertEqual(self.select(violations, upstream), [("A.swift", 31, "line_length")])


class AnnotationTests(unittest.TestCase):
    def test_writes_a_github_annotation(self):
        item = violation("A.swift", 12, severity="Error", reason="100% wrong\nreally")
        self.assertEqual(
            subject.annotation("A.swift", item),
            "::error file=A.swift,line=12::line_length: 100%25 wrong%0Areally",
        )


if __name__ == "__main__":
    unittest.main()
