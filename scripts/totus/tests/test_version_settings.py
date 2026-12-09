# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""The app shows Totus's own version and build number and keeps upstream's version for comparisons."""

import plistlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
CONFIG = ROOT / "firefox-ios" / "Client" / "Configuration"


def xcconfig_value(text, name):
    match = re.search(rf"^{name}\s*=\s*(.*?)\s*$", text, re.M)
    return match.group(1) if match else None


def info_plist(path):
    with open(ROOT / path, "rb") as handle:
        return plistlib.load(handle)


class VersionSettingsTests(unittest.TestCase):
    def test_totus_version_is_semantic_and_upstream_version_stays_upstream(self):
        totus = (CONFIG / "Totus.xcconfig").read_text(encoding="utf-8")
        self.assertRegex(xcconfig_value(totus, "TOTUS_VERSION"), r"^\d+\.\d+\.\d+$")
        self.assertRegex(xcconfig_value(totus, "TOTUS_BUILD_NUMBER"), r"^\d+$")
        self.assertIsNone(xcconfig_value(totus, "APP_VERSION"))
        upstream = (CONFIG / "version.xcconfig").read_text(encoding="utf-8")
        self.assertRegex(xcconfig_value(upstream, "APP_VERSION"), r"^\d+\.\d+$")

    def test_info_plists_use_the_totus_version(self):
        app = info_plist("firefox-ios/Client/Info.plist")
        self.assertEqual(app["CFBundleShortVersionString"], "$(TOTUS_VERSION)")
        self.assertEqual(app["CFBundleVersion"], "$(TOTUS_BUILD_NUMBER)")
        self.assertEqual(app["TotusUpstreamVersion"], "$(APP_VERSION)")
        share = info_plist("firefox-ios/Extensions/ShareTo/Info.plist")
        self.assertEqual(share["CFBundleShortVersionString"], "$(TOTUS_VERSION)")
        self.assertEqual(share["CFBundleVersion"], "$(TOTUS_BUILD_NUMBER)")

    def test_xcconfig_value(self):
        self.assertEqual(xcconfig_value("A = 1\nB = 0.1.0 \n", "B"), "0.1.0")
        self.assertIsNone(xcconfig_value("AB = 1\n", "B"))


if __name__ == "__main__":
    unittest.main()
