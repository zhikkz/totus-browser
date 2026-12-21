# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import json
import plistlib
import re
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import altstore_source as subject  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
SHA = "a" * 64


def entry(version, build="1"):
    return subject.release_entry(f"v{version}", f"Totus-{version}.ipa", 1000, SHA, build, "2027-01-05", "o/r")


class AltStoreSourceTests(unittest.TestCase):
    def test_the_repository_source_matches_the_app(self):
        source = json.loads((ROOT / "altstore/source.json").read_text(encoding="utf-8"))
        xcconfig = (ROOT / "firefox-ios/Client/Configuration/Totus.xcconfig").read_text(encoding="utf-8")
        prefix = re.search(r"^TOTUS_BUNDLE_ID_PREFIX = (\S+)$", xcconfig, re.M).group(1)
        info = plistlib.loads((ROOT / "firefox-ios/Client/Info.plist").read_bytes())
        entitlements = plistlib.loads((ROOT / "firefox-ios/Client/Totus/Entitlements/Totus.entitlements").read_bytes())

        self.assertEqual(len(source["apps"]), 1)
        app = source["apps"][0]
        self.assertEqual(app["bundleIdentifier"], prefix)
        usage = {key: value for key, value in info.items() if key.endswith("UsageDescription")}
        self.assertEqual(app["appPermissions"]["privacy"], usage)
        self.assertEqual(sorted(app["appPermissions"]["entitlements"]), sorted(entitlements))
        for item in app["versions"]:
            self.assertRegex(item["downloadURL"], r"^https://github\.com/zhikkz/totus-browser/releases/download/v")

    def test_release_entry_points_at_the_release(self):
        item = subject.release_entry("v0.1.0", "Totus-0.1.0.ipa", 1234, SHA, 57, "2027-01-05", "o/r")

        self.assertEqual(item["version"], "0.1.0")
        self.assertEqual(item["buildVersion"], "57")
        self.assertEqual(item["downloadURL"], "https://github.com/o/r/releases/download/v0.1.0/Totus-0.1.0.ipa")
        self.assertEqual(item["size"], 1234)
        self.assertEqual(item["sha256"], SHA)
        self.assertEqual(item["minOSVersion"], "18.4")

    def test_release_entry_refuses_prereleases_and_bad_values(self):
        with self.assertRaises(ValueError):
            subject.release_entry("v0.1.0-alpha.1", "Totus.ipa", 1, SHA, 1, "2027-01-05", "o/r")
        with self.assertRaises(ValueError):
            subject.release_entry("v0.1.0", "Totus.ipa", 1, "xyz", 1, "2027-01-05", "o/r")
        with self.assertRaises(ValueError):
            subject.release_entry("v0.1.0", "../Totus.ipa", 1, SHA, 1, "2027-01-05", "o/r")
        with self.assertRaises(ValueError):
            subject.release_entry("v0.1.0", "Totus.ipa", 0, SHA, 1, "2027-01-05", "o/r")

    def test_add_release_replaces_the_same_version_and_sorts_newest_first(self):
        source = {"apps": [{"versions": [entry("0.2.0"), entry("0.10.0"), entry("0.1.0", build="5")]}]}

        subject.add_release(source, entry("0.1.0", build="9"))

        versions = source["apps"][0]["versions"]
        self.assertEqual([item["version"] for item in versions], ["0.10.0", "0.2.0", "0.1.0"])
        self.assertEqual(versions[-1]["buildVersion"], "9")

    def test_main_writes_the_source(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            source = folder / "source.json"
            source.write_text(json.dumps({"apps": [{"name": "Totus", "versions": []}]}), encoding="utf-8")
            ipa = folder / "Totus-0.1.0.ipa"
            ipa.write_bytes(b"12345")
            output = io.StringIO()
            with redirect_stdout(output):
                status = subject.main(["--source", str(source), "--tag", "v0.1.0", "--ipa", str(ipa),
                                       "--sha256", SHA.upper(), "--build", "3", "--date", "2027-01-05",
                                       "--repo", "o/r"])

            self.assertEqual(status, 0, output.getvalue())
            written = json.loads(source.read_text(encoding="utf-8"))
            self.assertEqual(written["apps"][0]["versions"][0]["size"], 5)
            self.assertEqual(written["apps"][0]["versions"][0]["sha256"], SHA)
            with redirect_stdout(io.StringIO()):
                refused = subject.main(["--source", str(source), "--tag", "v0.2.0-beta", "--ipa", str(ipa),
                                        "--sha256", SHA, "--build", "4", "--date", "2027-01-05", "--repo", "o/r"])
            self.assertEqual(refused, 1)


if __name__ == "__main__":
    unittest.main()
