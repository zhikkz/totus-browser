# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import plistlib
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import brand_scan as subject  # noqa: E402

LICENSES = """<html><head><title>Acknowledgements</title></head><body>
<h2>Totus</h2><pre>Mozilla Public License, version 2.0
Mozilla Foundation is the license steward.</pre>
<h2>{heading}</h2><pre>Copyright Mozilla</pre></body></html>"""


class BrandScanTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.app = self.root / "Client.app"

    def write(self, relative, data):
        path = self.app / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data if isinstance(data, bytes) else data.encode())

    def findings(self):
        return [(path.split("/")[-1], value) for path, value in subject.scan(self.app)]

    def test_binary_strings_values_are_checked_and_keys_ignored(self):
        self.write("en.lproj/Menu.strings", plistlib.dumps(
            {"Firefox.Title": "Totus", "Other": "Sync with Firefox"}, fmt=plistlib.FMT_BINARY))

        self.assertEqual(self.findings(), [("Menu.strings", "Sync with Firefox")])

    def test_text_strings_in_utf16(self):
        self.write("de.lproj/InfoPlist.strings",
                   '"NSCameraUsageDescription" = "Mozilla möchte die Kamera nutzen";\n'.encode("utf-16"))

        self.assertEqual(self.findings(), [("InfoPlist.strings", "Mozilla möchte die Kamera nutzen")])

    def test_text_strings_with_bare_keys_and_multiline_values(self):
        self.write("en.lproj/InfoPlist.strings",
                   'NSCameraUsageDescription = "Firefox can use your camera";\n'
                   '"Widget.Search" = "Search in\nFirefox";\n')

        self.assertEqual(self.findings(), [("InfoPlist.strings", "Firefox can use your camera"),
                                           ("InfoPlist.strings", "Search in\nFirefox")])

    def test_stringsdict_and_transliterations(self):
        self.write("ja.lproj/Tabs.stringsdict", plistlib.dumps(
            {"tabs": {"NSStringLocalizedFormatKey": "%#@tabs@", "tabs": {"other": "%d 個のファイアフォックスのタブ"}}}))

        self.assertEqual(self.findings(), [("Tabs.stringsdict", "%d 個のファイアフォックスのタブ")])

    def test_urls_are_allowed(self):
        self.write("en.lproj/Help.strings", plistlib.dumps({"a": "Learn more at https://support.mozilla.org/kb"}))

        self.assertEqual(self.findings(), [])

    def test_info_plist_checks_only_visible_keys(self):
        self.write("Info.plist", plistlib.dumps({
            "CFBundleIdentifier": "org.mozilla.ios.Firefox",
            "NSUserActivityTypes": ["org.mozilla.ios.firefox.browsing"],
            "NSCameraUsageDescription": "Firefox uses your camera",
            "UIApplicationShortcutItems": [{"UIApplicationShortcutItemTitle": "New Firefox Tab",
                                            "UIApplicationShortcutItemType": "org.mozilla.NewTab"}],
        }))

        self.assertEqual(sorted(value for _, value in self.findings()),
                         ["Firefox uses your camera", "New Firefox Tab"])

    def test_framework_and_bundle_names_are_not_visible(self):
        self.write("Frameworks/RustMozillaAppServices.framework/Info.plist",
                   plistlib.dumps({"CFBundleName": "RustMozillaAppServices"}))
        self.write("Mozilla_Resources.bundle/Info.plist", plistlib.dumps({"CFBundleName": "Mozilla_Resources"}))
        self.write("PlugIns/ShareTo.appex/Info.plist", plistlib.dumps({"CFBundleDisplayName": "Firefox"}))

        self.assertEqual(self.findings(), [("Info.plist", "Firefox")])

    def test_excluded_folders_are_skipped(self):
        self.write("test-fixtures/test-mozilla-org.html", "<p>Download Firefox</p>")
        self.write("en.lproj/Menu.strings", plistlib.dumps({"a": "Firefox"}))

        findings = subject.scan(self.app, ["test-fixtures"])

        self.assertEqual(findings, [("en.lproj/Menu.strings", "Firefox")])
        self.assertEqual(len(subject.scan(self.app)), 2)

    def test_html_ignores_scripts_and_comments(self):
        self.write("Error.html", "<html><!-- Mozilla --><script>window.__firefox__ = {}</script>"
                                 "<body><p>Try again</p><p>Firefox can&#x27;t load this page</p></body></html>")

        self.assertEqual(self.findings(), [("Error.html", "Firefox can't load this page")])

    def test_licenses_page_checks_only_headings(self):
        self.write("Licenses.html", LICENSES.format(heading="Glean"))
        self.assertEqual(self.findings(), [])

        self.write("Licenses.html", LICENSES.format(heading="Firefox for iOS"))
        self.assertEqual(self.findings(), [("Licenses.html", "Firefox for iOS")])

    def test_nib_text(self):
        self.write("Base.lproj/LaunchScreen.storyboardc/01J-lp-oVM-view-Ze5-6b-2t3.nib",
                   b"NIBArchive\x01\x00\x00\x00UILabel\x00\x05Welcome to Firefox\x00")

        self.assertEqual(self.findings(), [("01J-lp-oVM-view-Ze5-6b-2t3.nib", "Welcome to Firefox")])

    def test_main_reads_ipa(self):
        ipa = self.root / "Totus.ipa"
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/Client.app/en.lproj/Menu.strings", plistlib.dumps({"a": "Totus"}))
        self.assertEqual(subject.main([str(ipa)]), 0)

        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/Client.app/en.lproj/Menu.strings", plistlib.dumps({"a": "Mozilla VPN"}))
        self.assertEqual(subject.main([str(ipa)]), 1)


HELP_PAGE = """# Totus Help

Totus 是基于 Firefox for iOS 源码修改的浏览器，与 Mozilla 无关联。请不要向 Mozilla 报告问题。

It is not affiliated with Mozilla: report problems here, not to Mozilla.

- [Ad blocking](#block-ads)

<a id="block-ads"></a>
## Ad blocking

Uses [EasyList](https://easylist.to/), see https://www.mozilla.org/x and `firefox-ios/Client`.
{line}
"""


class DocsScanTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.docs = Path(temporary.name) / "docs"
        (self.docs / "totus").mkdir(parents=True)

    def write(self, relative, text):
        (self.docs / relative).write_text(text, encoding="utf-8")

    def test_help_page_allows_disclaimers_urls_code_and_link_targets(self):
        self.write("help.md", HELP_PAGE.format(line=""))
        self.write("totus/PLAN.md", "# Plan\n\nUpstream Firefox sends telemetry to Mozilla.\n")
        self.assertEqual(subject.scan_docs(self.docs), [])

    def test_help_page_text_is_checked(self):
        self.write("help.md", HELP_PAGE.format(line="Works like Firefox Focus."))
        self.assertEqual(subject.scan_docs(self.docs), [("docs/help.md", "Works like Firefox Focus.")])

    def test_anchors_are_checked_in_every_file(self):
        self.write("help.md", HELP_PAGE.format(line='<a id="block-ads-firefox-ios"></a>'))
        self.write("totus/PLAN.md", '<a name="mozilla-services"></a>\n# Mozilla services\n')
        self.assertEqual(subject.scan_docs(self.docs), [
            ("docs/help.md", "anchor #block-ads-firefox-ios"),
            ("docs/totus/PLAN.md", "anchor #mozilla-services"),
        ])

    def test_main_with_docs(self):
        self.write("help.md", HELP_PAGE.format(line=""))
        with redirect_stdout(io.StringIO()):
            self.assertEqual(subject.main(["--docs", str(self.docs)]), 0)
            self.write("help.md", HELP_PAGE.format(line="Mozilla VPN"))
            self.assertEqual(subject.main(["--docs", str(self.docs)]), 1)

    def test_main_needs_path_or_docs(self):
        with redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                subject.main([])
            with self.assertRaises(SystemExit):
                subject.main(["Client.app", "--docs", "docs"])


if __name__ == "__main__":
    unittest.main()
