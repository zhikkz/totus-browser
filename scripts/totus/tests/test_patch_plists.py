# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import plistlib
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import patch_plists as subject  # noqa: E402

UPSTREAM_CLIENT = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
\t<key>CFBundleShortVersionString</key>
\t<string>$(APP_VERSION)</string>
\t<key>CFBundleVersion</key>
\t<string>1</string>
\t<key>LSApplicationQueriesSchemes</key>
\t<array>
\t\t<string>pocket</string>
\t\t<string>firefox-focus</string>
\t\t<string>firefox-klar</string>
\t\t<string>ymail</string>
\t</array>
\t<key>NSCameraUsageDescription</key>
\t<string>This lets you take and upload photos in Firefox.</string>
\t<key>SKAdNetworkItems</key>
\t<array>
\t\t<dict>
\t\t\t<key>SKAdNetworkIdentifier</key>
\t\t\t<string>example.skadnetwork</string>
\t\t</dict>
\t</array>
\t<key>UIBackgroundModes</key>
\t<array>
\t\t<string>audio</string>
\t\t<string>remote-notification</string>
\t</array>
</dict>
</plist>
"""


class PatchPlistsTests(unittest.TestCase):
    def test_client_plist(self):
        patched = plistlib.loads(subject.patch_client(UPSTREAM_CLIENT).encode())

        self.assertEqual(patched["CFBundleShortVersionString"], "$(TOTUS_VERSION)")
        self.assertEqual(patched["TotusUpstreamVersion"], "$(APP_VERSION)")
        self.assertEqual(patched["CFBundleVersion"], "$(TOTUS_BUILD_NUMBER)")
        self.assertEqual(patched["LSApplicationQueriesSchemes"], ["pocket", "ymail"])
        self.assertEqual(patched["UIBackgroundModes"], ["audio"])
        self.assertNotIn("SKAdNetworkItems", patched)
        self.assertEqual(patched["NSCameraUsageDescription"], "This lets you take and upload photos in Totus.")

    def test_share_extension_plist_has_no_upstream_version_key(self):
        patched = plistlib.loads(subject.patch_share_extension(UPSTREAM_CLIENT).encode())

        self.assertEqual(patched["CFBundleShortVersionString"], "$(TOTUS_VERSION)")
        self.assertEqual(patched["CFBundleVersion"], "$(TOTUS_BUILD_NUMBER)")
        self.assertNotIn("TotusUpstreamVersion", patched)

    def test_patching_is_idempotent(self):
        once = subject.patch_client(UPSTREAM_CLIENT)
        self.assertEqual(subject.patch_client(once), once)
        once = subject.patch_share_extension(UPSTREAM_CLIENT)
        self.assertEqual(subject.patch_share_extension(once), once)

    def test_repository_plists_are_patched(self):
        for path, patch in ((subject.CLIENT_PLIST, subject.patch_client),
                            (subject.SHARE_PLIST, subject.patch_share_extension)):
            text = path.read_text(encoding="utf-8")
            self.assertEqual(patch(text), text, f"run scripts/totus/patch_plists.py: {path}")


if __name__ == "__main__":
    unittest.main()
