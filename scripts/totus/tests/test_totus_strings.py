# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Totus.strings is complete in English and Simplified Chinese and matches the keys the code uses."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
RESOURCES = ROOT / "firefox-ios" / "Client" / "Totus" / "Resources"
SOURCES = ROOT / "firefox-ios" / "Client" / "Totus" / "Sources"
LOCALIZATIONS = ("en", "zh-CN")

ENTRY = re.compile(r'^"((?:[^"\\]|\\.)+)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$', re.M)
CALL = re.compile(r'NSLocalizedString\(\s*"([^"]+)",\s*tableName: TotusStrings\.table,\s*value: "((?:[^"\\]|\\.)*)"')
FORMAT = re.compile(r"%(?:\d+\$)?[@dfsu]|%ld|%lld")


def parse_strings(text):
    return dict(ENTRY.findall(text))


def code_strings(swift):
    return dict(CALL.findall(swift))


def table(localization):
    return parse_strings((RESOURCES / f"{localization}.lproj" / "Totus.strings").read_text(encoding="utf-8"))


class TotusStringsTests(unittest.TestCase):
    def test_tables_have_the_same_keys_and_formats(self):
        english, chinese = table("en"), table("zh-CN")
        self.assertTrue(english)
        self.assertEqual(set(english), set(chinese))
        for key, value in english.items():
            self.assertTrue(chinese[key].strip(), key)
            self.assertEqual(sorted(FORMAT.findall(value)), sorted(FORMAT.findall(chinese[key])), key)

    def test_code_uses_keys_from_the_tables_with_the_english_value(self):
        used = {}
        for path in SOURCES.rglob("*.swift"):
            used.update(code_strings(path.read_text(encoding="utf-8")))
        self.assertTrue(used)
        english = table("en")
        for key, value in used.items():
            self.assertEqual(english.get(key), value, key)

    def test_parsers(self):
        self.assertEqual(parse_strings('/* c */\n"A.B" = "x \\"y\\" %@";\n'), {"A.B": 'x \\"y\\" %@'})
        swift = 'NSLocalizedString(\n    "A.B",\n    tableName: TotusStrings.table,\n    value: "v %@",\n    comment: "c")'
        self.assertEqual(code_strings(swift), {"A.B": "v %@"})


if __name__ == "__main__":
    unittest.main()
