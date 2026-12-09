# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import hashlib
import io
import json
import re
import sys
import tarfile
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import update_eruda as subject  # noqa: E402

LOADER = ('function so(e){var t="eruda"+Ke()(e);if(!window[t]){var n=location.protocol;Ze()(n,"http")||(n="http:"),'
          'oo()("".concat(n,"//cdn.jsdelivr.net/npm/eruda-").concat(e,"@").concat(co[e]),function(){})}}')
NAMED_CLASS = ('var u=function(){};if(!s)try{u=new Function("toArr","return function "+l+"(){};")(r)}'
               'catch(e){}return u')
SCRIPT = f'/*! eruda v{subject.VERSION} */\n{LOADER};{NAMED_CLASS};var link="https://eruda.liriliri.io";'
SOURCE_MAP = {"sources": ["webpack://eruda/./src/index.js", "webpack://eruda/./node_modules/licia/each.js",
                          "webpack://eruda/./node_modules/@babel/runtime/helpers/esm/typeof.js",
                          "webpack://eruda/./node_modules/licia/map.js"]}


def tarball(script=SCRIPT, version=subject.VERSION, licence="MIT", source_map=SOURCE_MAP):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
        files = {"package.json": json.dumps({"name": "eruda", "version": version, "license": licence}),
                 "eruda.js": script}
        if source_map is not None:
            files["eruda.js.map"] = json.dumps(source_map)
        for name, text in files.items():
            data = text.encode()
            info = tarfile.TarInfo(f"package/{name}")
            info.size = len(data)
            archive.addfile(info, io.BytesIO(data))
    return buffer.getvalue()


class PatchTests(unittest.TestCase):
    def test_disables_the_plugin_loader_and_its_address(self):
        patched = subject.disable_plugin_loader(SCRIPT)
        self.assertIn("if(!1){var n=location.protocol;", patched)
        self.assertNotIn("cdn.jsdelivr.net", patched)
        self.assertIn('"//plugins.invalid/eruda-"', patched)

    def test_refuses_a_changed_plugin_loader(self):
        with self.assertRaisesRegex(ValueError, "plugin loader"):
            subject.disable_plugin_loader(SCRIPT.replace("if(!window[t])", "if(!window.plugins[t])"))
        with self.assertRaisesRegex(ValueError, "plugin loader"):
            subject.disable_plugin_loader(SCRIPT + LOADER)

    def test_refuses_a_cdn_address_outside_the_loader(self):
        script = SCRIPT.replace('"//cdn.jsdelivr.net/npm/eruda-"', '"//elsewhere/"') + \
            ';var x="//cdn.jsdelivr.net/npm/eruda-";'
        with self.assertRaisesRegex(ValueError, "not inside the plugin loader"):
            subject.disable_plugin_loader(script)

    def test_refuses_other_remote_addresses(self):
        with self.assertRaisesRegex(ValueError, "cdn.example.com"):
            subject.disable_plugin_loader(SCRIPT + 'var s="https://cdn.example.com/x.js";')
        with self.assertRaisesRegex(ValueError, "unpkg.com"):
            subject.disable_plugin_loader(SCRIPT + "var s='//unpkg.com/x';")

    def test_allows_links_namespaces_and_hostless_strings(self):
        script = SCRIPT + 'var a="https://ko-fi.com/surunzi",b="http://www.w3.org/2000/svg",c="//",d="https://";'
        subject.disable_plugin_loader(script)

    def test_disables_named_classes(self):
        patched = subject.disable_named_classes(SCRIPT)
        self.assertIn('if(!1)try{u=new Function("toArr",', patched)
        self.assertNotIn("if(!s)", patched)

    def test_refuses_changed_named_classes(self):
        with self.assertRaisesRegex(ValueError, "found 0"):
            subject.disable_named_classes(SCRIPT.replace('"toArr"', '"args"'))
        with self.assertRaisesRegex(ValueError, "found 2"):
            subject.disable_named_classes(SCRIPT + NAMED_CLASS)

    def test_patch_applies_both_changes_under_a_header(self):
        patched = subject.patch(SCRIPT)
        self.assertTrue(patched.startswith(subject.HEADER))
        self.assertIn("if(!1){var n=location.protocol;", patched)
        self.assertIn("if(!1)try{u=new Function", patched)


class PackageTests(unittest.TestCase):
    def test_integrity_matches_npm_format(self):
        self.assertEqual(subject.integrity(b""), "sha512-z4PhNX7vuL3xVChQ1m2AB9Yg5AULVxXcg/SpIdNs6c5H0NE8XYXysP+DGNKHfu"
                                                 "wvY7kxvUdBeoGlODJ6+SfaPg==")

    def test_reads_the_package(self):
        package, script, source_map = subject.read_package(tarball())
        self.assertEqual(package["version"], subject.VERSION)
        self.assertEqual(script, SCRIPT)
        self.assertEqual(source_map, SOURCE_MAP)
        self.assertIsNone(subject.read_package(tarball(source_map=None))[2])

    def test_lists_bundled_packages(self):
        self.assertEqual(subject.bundled_packages(SOURCE_MAP), ["@babel/runtime", "eruda", "licia"])
        self.assertEqual(subject.bundled_packages(None), [])

    def test_tarball_url(self):
        self.assertEqual(subject.tarball_url("1.2.3"), "https://registry.npmjs.org/eruda/-/eruda-1.2.3.tgz")


class MainTests(unittest.TestCase):
    def run_main(self, data, args=()):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "DevTools" / "eruda.min.js"
            requests = []

            def get(url):
                requests.append(url)
                return data
            stdout, stderr = io.StringIO(), io.StringIO()
            with mock.patch.object(subject, "INTEGRITY", subject.integrity(data)), \
                    redirect_stdout(stdout), redirect_stderr(stderr):
                status = subject.main(["--output", str(output), *args], get=get)
            text = output.read_text(encoding="utf-8") if output.exists() else None
            return status, text, requests, stdout.getvalue(), stderr.getvalue()

    def test_writes_the_patched_script(self):
        status, text, requests, stdout, _ = self.run_main(tarball())
        self.assertEqual(status, 0)
        self.assertEqual(requests, [subject.tarball_url()])
        self.assertEqual(text, subject.patch(SCRIPT))
        self.assertIn(hashlib.sha256(text.encode()).hexdigest(), stdout)
        self.assertIn("@babel/runtime, eruda, licia", stdout)

    def test_rejects_a_tarball_that_does_not_match_the_integrity(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "eruda.min.js"
            stderr = io.StringIO()
            with redirect_stderr(stderr):
                status = subject.main(["--output", str(output)], get=lambda url: tarball())
            self.assertEqual(status, 1)
            self.assertFalse(output.exists())
            self.assertIn("integrity", stderr.getvalue())

    def test_rejects_another_version_or_licence(self):
        for data in (tarball(version="0.0.1"), tarball(licence="GPL-3.0")):
            status, text, _, _, stderr = self.run_main(data)
            self.assertEqual(status, 1)
            self.assertIsNone(text)
            self.assertIn("Unexpected package", stderr)

    def test_reports_a_script_it_cannot_patch(self):
        status, text, _, _, stderr = self.run_main(tarball(script=NAMED_CLASS))
        self.assertEqual(status, 1)
        self.assertIsNone(text)
        self.assertIn("plugin loader", stderr)

    def test_reads_a_local_tarball(self):
        data = tarball()
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "eruda.tgz"
            path.write_bytes(data)
            status, text, requests, _, _ = self.run_main(data, ["--tarball", str(path)])
        self.assertEqual(status, 0)
        self.assertEqual(requests, [])
        self.assertEqual(text, subject.patch(SCRIPT))


class VendoredFileTests(unittest.TestCase):
    """The bundled file is the one the script produces, and the notices describe it."""

    def setUp(self):
        self.data = subject.OUTPUT.read_bytes()
        self.notices = (subject.ROOT / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8")
        self.licence = (subject.OUTPUT.parent / "Eruda-LICENSE.md").read_text(encoding="utf-8")

    def test_file_is_patched(self):
        text = self.data.decode("utf-8")
        self.assertTrue(text.startswith(subject.HEADER))
        self.assertIn(f"eruda v{subject.VERSION} ", text)
        self.assertNotIn("cdn.jsdelivr.net", text)
        self.assertNotIn('if(!s)try{u=new Function("toArr"', text)

    def test_notices_name_the_file_hash_version_and_integrity(self):
        section = self.notices[self.notices.index("### Eruda"):]
        section = section[:section.index("\n## ")] if "\n## " in section else section
        self.assertIn(hashlib.sha256(self.data).hexdigest(), section)
        self.assertIn(f"{subject.VERSION}", section)
        self.assertIn(subject.INTEGRITY, section)

    def test_licence_file_names_version_and_integrity(self):
        self.assertIn(f"Eruda](https://github.com/liriliri/eruda) {subject.VERSION}", self.licence)
        self.assertIn(subject.INTEGRITY, self.licence)
        self.assertTrue(re.search(r"^The MIT License \(MIT\)$", self.licence, re.M))


if __name__ == "__main__":
    unittest.main()
