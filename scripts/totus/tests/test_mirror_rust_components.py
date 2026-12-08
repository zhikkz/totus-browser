# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import mirror_rust_components as subject  # noqa: E402

PACKAGE = '''// swift-tools-version: 5.10
import PackageDescription

let checksum = "aaa"
let version = "164.0.1"
let url = "https://example.invalid/task/artifacts/public/build/MozillaRustComponents.xcframework.zip"

// Focus
let focusChecksum = "bbb"
let focusUrl = "https://example.invalid/task/artifacts/public/build/FocusRustComponents.xcframework.zip"
'''


class MirrorRustComponentsTests(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.dict("os.environ", {"GITHUB_REPOSITORY": "owner/repo"})
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_read_package_finds_both_archives(self):
        artifacts = subject.read_package(PACKAGE)

        self.assertEqual([a.url_var for a in artifacts], ["url", "focusUrl"])
        self.assertEqual([a.checksum for a in artifacts], ["aaa", "bbb"])
        self.assertEqual(artifacts[0].asset_name, "MozillaRustComponents-164.0.1.xcframework.zip")

    def test_mirror_url_uses_versioned_release(self):
        artifact = subject.read_package(PACKAGE)[0]

        self.assertEqual(
            subject.mirror_url(artifact),
            "https://github.com/owner/repo/releases/download/rust-components-164.0.1/"
            "MozillaRustComponents-164.0.1.xcframework.zip",
        )

    def test_rewrite_changes_urls_and_keeps_checksums(self):
        artifacts = subject.read_package(PACKAGE)
        assets = {a.asset_name for a in artifacts}
        with mock.patch.object(subject, "release_assets", return_value=assets):
            text = subject.rewrite(PACKAGE, artifacts)

        rewritten = subject.read_package(text)
        self.assertTrue(all(subject.is_mirror(a.url) for a in rewritten))
        self.assertEqual([a.checksum for a in rewritten], ["aaa", "bbb"])
        self.assertIn('let checksum = "aaa"', text)

    def test_rewrite_refuses_missing_assets(self):
        artifacts = subject.read_package(PACKAGE)
        with mock.patch.object(subject, "release_assets", return_value=set()):
            with self.assertRaises(SystemExit):
                subject.rewrite(PACKAGE, artifacts)

    def test_rewrite_is_idempotent(self):
        artifacts = subject.read_package(PACKAGE)
        assets = {a.asset_name for a in artifacts}
        with mock.patch.object(subject, "release_assets", return_value=assets):
            once = subject.rewrite(PACKAGE, artifacts)
            twice = subject.rewrite(once, subject.read_package(once))

        self.assertEqual(once, twice)

    def test_read_package_requires_every_variable(self):
        with self.assertRaises(SystemExit):
            subject.read_package(PACKAGE.replace('let focusChecksum = "bbb"\n', ""))


if __name__ == "__main__":
    unittest.main()
