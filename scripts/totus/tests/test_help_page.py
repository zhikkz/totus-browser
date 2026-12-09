# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""The help page has an explicit anchor for every topic the app links to a section of."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
HELP_PAGE = ROOT / "docs" / "help.md"
SUPPORT_UTILS = ROOT / "BrowserKit" / "Sources" / "Shared" / "TotusSupportUtils.swift"


def topics_with_section(swift):
    block = re.search(r"topicsWithSection: Set<String> = \[(.*?)\]", swift, re.S)
    return set(re.findall(r'"([^"]+)"', block.group(1)))


def anchors(markdown):
    return re.findall(r'<a id="([^"]+)"></a>', markdown)


class HelpPageTests(unittest.TestCase):
    def setUp(self):
        self.markdown = HELP_PAGE.read_text(encoding="utf-8")
        self.anchors = anchors(self.markdown)

    def test_every_topic_with_a_section_has_an_anchor(self):
        topics = topics_with_section(SUPPORT_UTILS.read_text(encoding="utf-8"))
        self.assertTrue(topics)
        self.assertEqual(topics - set(self.anchors), set())

    def test_anchors_are_unique(self):
        self.assertEqual(len(self.anchors), len(set(self.anchors)))

    def test_contents_links_point_at_anchors(self):
        links = re.findall(r"\]\(#([^)]+)\)", self.markdown)
        self.assertTrue(links)
        self.assertEqual(set(links) - set(self.anchors), set())

    def test_helpers(self):
        self.assertEqual(topics_with_section('topicsWithSection: Set<String> = [\n    "a",\n    "b",\n]'), {"a", "b"})
        self.assertEqual(anchors('<a id="x"></a>\n## X\n<a id="y"></a>'), ["x", "y"])


if __name__ == "__main__":
    unittest.main()
