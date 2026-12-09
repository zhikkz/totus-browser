# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import upstream_removed as subject  # noqa: E402

LIST = """# comment
.github/workflows/*
!.github/workflows/totus-*
.github/CODEOWNERS
"""


class PatternTests(unittest.TestCase):
    def test_globs_and_exclusions(self):
        patterns = subject.load_patterns(LIST)

        self.assertTrue(subject.matches(".github/workflows/firefox-ios-ui-tests.yml", patterns))
        self.assertTrue(subject.matches(".github/workflows/nested/job.yml", patterns))
        self.assertFalse(subject.matches(".github/workflows/totus-ci.yml", patterns))
        self.assertTrue(subject.matches(".github/CODEOWNERS", patterns))
        self.assertFalse(subject.matches("docs/CODEOWNERS", patterns))

    def test_repository_has_no_removed_file(self):
        with redirect_stdout(io.StringIO()) as output:
            status = subject.main(["upstream_removed.py", "check"])
        self.assertEqual(status, 0, output.getvalue())

    def test_regenerated_list_matches_the_shipped_disconnect_lists(self):
        patterns = subject.load_patterns(subject.REGENERATED.read_text(encoding="utf-8"))
        listed = [path for path in subject.tracked_paths() if subject.matches(path, patterns)]
        self.assertEqual(len(listed), 10, listed)


class MergeTests(unittest.TestCase):
    """Runs the script against a real modify/delete conflict in a scratch repository."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        self.list = self.root / "removed.txt"
        self.list.write_text(LIST)
        self.regenerated = self.root / "regenerated.txt"
        self.regenerated.write_text("lists/*.json\n")
        self.originals = (subject.ROOT, subject.LIST, subject.REGENERATED)
        subject.ROOT, subject.LIST, subject.REGENERATED = self.root, self.list, self.regenerated
        self.git("init", "-q", "-b", "upstream")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "Test")
        self.write(".github/CODEOWNERS", "* @upstream\n")
        self.write("README.md", "upstream\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "base")
        self.git("checkout", "-q", "-b", "totus")
        self.git("rm", "-q", ".github/CODEOWNERS")
        self.git("commit", "-q", "-m", "remove CODEOWNERS")
        self.git("checkout", "-q", "upstream")
        self.write(".github/CODEOWNERS", "* @upstream @more\n")
        self.write(".github/workflows/release.yml", "on: push\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "upstream changes")
        self.git("checkout", "-q", "totus")

    def tearDown(self):
        subject.ROOT, subject.LIST, subject.REGENERATED = self.originals
        self.directory.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True, text=True).stdout

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def run_script(self, command):
        with redirect_stdout(io.StringIO()):
            return subject.main(["upstream_removed.py", command])

    def test_resolve_deletes_changed_files_and_clean_deletes_added_ones(self):
        merge = subprocess.run(["git", "merge", "--no-edit", "upstream"], cwd=self.root, capture_output=True)
        self.assertNotEqual(merge.returncode, 0, "expected a modify/delete conflict")

        self.assertEqual(self.run_script("resolve"), 0)
        self.git("commit", "-q", "--no-edit")
        self.assertEqual(self.run_script("check"), 1)
        self.assertEqual(self.run_script("clean"), 0)

        self.assertEqual(self.run_script("check"), 0)
        self.assertFalse((self.root / ".github/CODEOWNERS").exists())
        self.assertIn("D  .github/workflows/release.yml", self.git("status", "--short"))

    def test_resolve_leaves_other_conflicts(self):
        self.write("README.md", "totus\n")
        self.git("commit", "-q", "-am", "totus readme")
        self.git("checkout", "-q", "upstream")
        self.write("README.md", "upstream 2\n")
        self.git("commit", "-q", "-am", "upstream readme")
        self.git("checkout", "-q", "totus")
        subprocess.run(["git", "merge", "--no-edit", "upstream"], cwd=self.root, capture_output=True)

        self.assertEqual(self.run_script("resolve"), 1)
        self.assertEqual(subject.unmerged_paths(), ["README.md"])

    def test_resolve_takes_upstreams_regenerated_lists(self):
        self.git("checkout", "-q", "upstream")
        self.write("lists/kept.json", "[1]\n")
        self.write("lists/dropped.json", "[1]\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "lists")
        self.git("checkout", "-q", "totus")
        subprocess.run(["git", "merge", "--no-edit", "upstream"], cwd=self.root, capture_output=True)
        self.assertEqual(self.run_script("resolve"), 0)
        self.git("commit", "-q", "--no-edit")
        self.write("lists/kept.json", "[2]\n")
        self.write("lists/dropped.json", "[2]\n")
        self.git("commit", "-q", "-am", "totus lists")
        self.git("checkout", "-q", "upstream")
        self.write("lists/kept.json", "[3]\n")
        self.git("rm", "-q", "lists/dropped.json")
        self.git("commit", "-q", "-am", "upstream lists")
        self.git("checkout", "-q", "totus")
        merge = subprocess.run(["git", "merge", "--no-edit", "upstream"], cwd=self.root, capture_output=True)
        self.assertNotEqual(merge.returncode, 0, "expected conflicts on the lists")

        self.assertEqual(self.run_script("resolve"), 0)

        self.assertEqual(subject.unmerged_paths(), [])
        self.assertEqual((self.root / "lists/kept.json").read_text(), "[3]\n")
        self.assertFalse((self.root / "lists/dropped.json").exists())


if __name__ == "__main__":
    unittest.main()
