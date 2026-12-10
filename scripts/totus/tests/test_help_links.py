# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import help_links as subject  # noqa: E402

TABLE = '''
    public static let topics: [String: HelpPageSection] = [
        "block-ads-firefox-ios": .anchor("block-ads"),
        "ios-studies": .top,
    ]
'''
PAGE = '- [Ad blocking](#block-ads)\n\n<a id="block-ads"></a>\n## Ad blocking\n'


class HelpLinksTests(unittest.TestCase):
    def test_the_repository_passes(self):
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main()
        self.assertEqual(status, 0, output.getvalue())

    def test_table_reads_anchors_and_the_top_of_the_page(self):
        self.assertEqual(subject.table(TABLE), {"block-ads-firefox-ios": "block-ads", "ios-studies": None})

    def test_topics_in_code_resolves_literals_and_constants(self):
        files = {
            Path("A.swift"): 'let url = SupportUtils.URLForTopic("ios-studies")\n'
                             'SupportUtils.URLForTopic(AdBlockerSetting.learnMoreTopic)',
            Path("B.swift"): 'static let learnMoreTopic = "block-ads-firefox-ios"\n'
                             'public static func URLForTopic(_ topic: String) -> URL?',
        }
        topics, problems = subject.topics_in_code(files)
        self.assertEqual(problems, [])
        self.assertEqual(topics, {"ios-studies": ["A.swift"], "block-ads-firefox-ios": ["A.swift"]})

    def test_topics_in_code_reports_a_topic_it_cannot_resolve(self):
        topics, problems = subject.topics_in_code({Path("A.swift"): "SupportUtils.URLForTopic(topicName)"})
        self.assertEqual(topics, {})
        self.assertEqual(len(problems), 1)
        self.assertIn("topicName", problems[0])

    def test_a_consistent_table_has_no_problems(self):
        code = {"block-ads-firefox-ios": ["A.swift"], "ios-studies": ["B.swift"]}
        self.assertEqual(subject.problems(code, subject.table(TABLE), PAGE), [])

    def test_a_topic_used_in_code_must_be_in_the_table(self):
        code = {"block-ads-firefox-ios": ["A.swift"], "ios-studies": ["B.swift"], "new-topic": ["C.swift"]}
        found = subject.problems(code, subject.table(TABLE), PAGE)
        self.assertEqual(found, ["new-topic: used in C.swift but missing from the topics table"])

    def test_a_topic_no_longer_used_must_leave_the_table(self):
        found = subject.problems({"ios-studies": ["B.swift"]}, subject.table(TABLE), PAGE)
        self.assertEqual(found, ["block-ads-firefox-ios: in the topics table but no longer used in the code"])

    def test_an_anchor_must_exist_and_not_name_a_brand(self):
        code = {"a": ["A.swift"], "b": ["B.swift"]}
        found = subject.problems(code, {"a": "missing", "b": "firefox-help"}, '<a id="firefox-help"></a>')
        self.assertEqual(found, [
            "a: the help page has no anchor #missing",
            "#firefox-help: anchors must not name Firefox or Mozilla",
        ])

    def test_page_anchors_must_be_unique_and_contents_links_must_resolve(self):
        page = '[X](#x) [Y](#y)\n<a id="x"></a>\n<a id="x"></a>\n<a id="Mozilla-x"></a>'
        self.assertEqual(subject.problems({}, {}, page), [
            "#Mozilla-x: anchors must not name Firefox or Mozilla",
            "#x: the help page has this anchor more than once",
            "#y: the help page links to an anchor it does not have",
        ])


if __name__ == "__main__":
    unittest.main()
