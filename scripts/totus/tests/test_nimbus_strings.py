# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import nimbus_strings as subject  # noqa: E402

FEATURE = """features:
  onboarding:
    defaults:
      - value:
          title: Onboarding/Welcome.Title.v1
          body: "Onboarding/Welcome.Body.v1"
          # title: Onboarding/Commented.Out.v1
          link: https://example.com/page
          buttons:
            - title: Default Browser/Card.Button.v2
"""


class NimbusStringsTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        (self.root / "nimbus-features").mkdir()
        (self.root / "nimbus-features" / "onboarding.yaml").write_text(FEATURE, encoding="utf-8")

    def tearDown(self):
        self.directory.cleanup()

    def write(self, folder, language, table, entries, encoding="utf-8"):
        path = self.root / folder / f"{language}.lproj" / f"{table}.strings"
        path.parent.mkdir(parents=True, exist_ok=True)
        text = "/* A comment */\n" + "".join(f'"{key}" = "{value}";\n' for key, value in entries.items())
        path.write_text(text, encoding=encoding)

    def run_main(self):
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main(["nimbus_strings.py", "--root", str(self.root)])
        return status, output.getvalue()

    def test_references_skip_comments_and_links(self):
        self.assertEqual(subject.references(self.root / "nimbus-features"), {
            ("Default Browser", "Card.Button.v2"): ["onboarding.yaml"],
            ("Onboarding", "Welcome.Body.v1"): ["onboarding.yaml"],
            ("Onboarding", "Welcome.Title.v1"): ["onboarding.yaml"],
        })

    def test_passes_when_every_reference_has_both_languages(self):
        self.write("Shared/Supporting Files", "en-US", "Onboarding", {"Welcome.Title.v1": "Hi", "Welcome.Body.v1": "Body"})
        self.write("Shared/Supporting Files", "zh-CN", "Onboarding", {"Welcome.Title.v1": "你好"}, encoding="utf-16")
        self.write("Shared", "zh-CN", "Onboarding", {"Welcome.Body.v1": "正文"})
        self.write("Shared", "en", "Default Browser", {"Card.Button.v2": "Learn"})
        self.write("Shared", "zh-CN", "Default Browser", {"Card.Button.v2": "了解"})

        status, output = self.run_main()

        self.assertEqual(status, 0)
        self.assertIn("Checked 3 text references", output)
        self.assertNotIn("No Chinese string", output)

    def test_missing_english_fails_and_missing_chinese_is_listed(self):
        self.write("Shared/Supporting Files", "en-US", "Onboarding", {"Welcome.Title.v1": "Hi"})
        self.write("Shared/Supporting Files", "zh-CN", "Onboarding", {"Welcome.Body.v1": "正文"})
        self.write("Shared", "en", "Default Browser", {"Card.Button.v2": "Learn"})

        status, output = self.run_main()

        self.assertEqual(status, 1)
        self.assertIn("No Chinese string, shows English: Onboarding/Welcome.Title.v1 (onboarding.yaml)", output)
        self.assertIn("No Chinese string, shows English: Default Browser/Card.Button.v2", output)
        self.assertIn("::error title=Nimbus text without a string::Onboarding/Welcome.Body.v1", output)

    def test_fails_without_references(self):
        (self.root / "nimbus-features" / "onboarding.yaml").write_text("features: {}\n", encoding="utf-8")

        status, _ = self.run_main()

        self.assertEqual(status, 1)


if __name__ == "__main__":
    unittest.main()
