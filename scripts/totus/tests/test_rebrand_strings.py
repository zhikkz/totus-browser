# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import rebrand_strings as subject  # noqa: E402

STRINGS = '''/* Search in Firefox. Do not translate the word Firefox */
"TodayWidget.SearchInFirefoxV2" = "Search in
Firefox";
NSCameraUsageDescription = "Firefox can use your camera.";
"Settings.Help" = "Visit https://support.mozilla.org for Firefox help";
"Mozilla.Key" = "Plain";
'''


class RebrandStringsTests(unittest.TestCase):
    def test_rebrand_replaces_names_and_keeps_urls(self):
        self.assertEqual(subject.rebrand("Firefox by Mozilla"), "Totus by Totus")
        self.assertEqual(subject.rebrand("FIREFOX"), "TOTUS")
        self.assertEqual(subject.rebrand("See firefox.com/pair"), "See firefox.com/pair")
        self.assertEqual(subject.rebrand("ファイアフォックス"), "Totus")
        self.assertEqual(subject.rebrand("\U0001F98A Firefox"), "Totus")

    def test_remaining_ignores_urls(self):
        self.assertFalse(subject.remaining("https://support.mozilla.org/kb"))
        self.assertTrue(subject.remaining("Firefox Suggest"))

    def test_process_changes_values_only(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Today.strings"
            path.write_text(STRINGS, encoding="utf-8")

            changed, _ = subject.process(path, check=False)
            text = path.read_text(encoding="utf-8")

        self.assertEqual(changed, 1)
        self.assertIn('"TodayWidget.SearchInFirefoxV2" = "Search in\nTotus";', text)
        self.assertIn('NSCameraUsageDescription = "Totus can use your camera.";', text)
        self.assertIn('"Visit https://support.mozilla.org for Totus help"', text)
        self.assertIn('"Mozilla.Key" = "Plain";', text)
        self.assertIn("/* Search in Firefox. Do not translate the word Firefox */", text)

    def test_check_reports_values(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "InfoPlist.strings"
            path.write_text(STRINGS, encoding="utf-8")

            _, findings = subject.process(path, check=True)

        self.assertEqual(findings, ["Search in\nFirefox", "Firefox can use your camera.",
                                    "Visit https://support.mozilla.org for Firefox help"])


if __name__ == "__main__":
    unittest.main()
