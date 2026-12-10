# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Checks that the hosts CI's tracker page loads are blocked, or for the control not blocked, by the bundled
Disconnect lists in each tracking protection mode."""

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PAGES = ROOT / "scripts/totus/ci/pages"
LISTS = ROOT / "firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios"
CONTENT_BLOCKER = ROOT / "firefox-ios/Client/ContentBlocker/ContentBlocker.swift"
PAGE_DOMAIN = "127.0.0.1"


def hosts():
    lines = (PAGES / "trackers.txt").read_text().splitlines()
    return [tuple(line.split()) for line in lines if line.strip() and not line.startswith("#")]


def mode_lists():
    """`{"basic": [file name, …], "strict": […]}`, as ContentBlocker.swift compiles them."""
    source = CONTENT_BLOCKER.read_text()
    files = dict(re.findall(r'case (\w+) = "(disconnect-[\w-]+)"', source))
    modes = {}
    for mode in ("basic", "strict"):
        body = re.search(rf"static var {mode}: \[BlocklistFileName\] \{{(.*?)\}}", source, re.S).group(1)
        modes[mode] = [files[name] for name in re.findall(r"\.(\w+)", body)]
    return modes


def domain_matches(domain, patterns):
    return any(domain == pattern.lstrip("*") or (pattern.startswith("*") and domain.endswith("." + pattern[1:]))
               for pattern in patterns)


def blocks(rule, url, page_domain=PAGE_DOMAIN):
    """Whether a WebKit content rule blocks a third-party image request for `url` on a page from `page_domain`."""
    trigger = rule["trigger"]
    if rule["action"]["type"] != "block":
        return False
    flags = 0 if trigger.get("url-filter-is-case-sensitive") else re.IGNORECASE
    if not re.search(trigger["url-filter"], url, flags):
        return False
    if "third-party" not in trigger.get("load-type", ["third-party"]):
        return False
    if "image" not in trigger.get("resource-type", ["image"]):
        return False
    if "if-domain" in trigger and not domain_matches(page_domain, trigger["if-domain"]):
        return False
    return not domain_matches(page_domain, trigger.get("unless-domain", []))


def blocking_rules(file_names, url):
    return [rule for name in file_names for rule in json.loads((LISTS / f"{name}.json").read_text())
            if blocks(rule, url)]


class MatcherTests(unittest.TestCase):
    RULE = {"action": {"type": "block"},
            "trigger": {"url-filter": "^https?://([^/]+\\.)?tracker\\.example", "load-type": ["third-party"],
                        "unless-domain": ["*tracker-owner.example"]}}

    def test_blocks_the_domain_and_its_subdomains(self):
        self.assertTrue(blocks(self.RULE, "https://tracker.example/favicon.ico"))
        self.assertTrue(blocks(self.RULE, "https://cdn.tracker.example/favicon.ico"))
        self.assertFalse(blocks(self.RULE, "https://other.example/favicon.ico"))

    def test_unless_domain_exempts_the_owner(self):
        self.assertFalse(blocks(self.RULE, "https://tracker.example/x", page_domain="tracker-owner.example"))
        self.assertFalse(blocks(self.RULE, "https://tracker.example/x", page_domain="www.tracker-owner.example"))

    def test_other_actions_and_resource_types_do_not_block(self):
        cookies = {"action": {"type": "block-cookies"}, "trigger": self.RULE["trigger"]}
        scripts = {"action": {"type": "block"}, "trigger": {**self.RULE["trigger"], "resource-type": ["script"]}}
        self.assertFalse(blocks(cookies, "https://tracker.example/x"))
        self.assertFalse(blocks(scripts, "https://tracker.example/x"))

    def test_mode_lists_follow_the_content_blocker(self):
        modes = mode_lists()
        self.assertIn("disconnect-block-fingerprinting", modes["basic"])
        self.assertIn("disconnect-block-advertising", modes["strict"])
        self.assertNotIn("disconnect-block-advertising", modes["basic"])


class TrackerPageTests(unittest.TestCase):
    def test_the_page_has_one_control_and_some_trackers(self):
        categories = [category for _, category in hosts()]
        self.assertEqual(categories.count("control"), 1)
        self.assertGreaterEqual(len(categories), 3)

    def test_trackers_are_blocked_in_every_mode(self):
        for mode, file_names in mode_lists().items():
            for host, category in hosts():
                if category == "control":
                    continue
                with self.subTest(mode=mode, host=host):
                    rules = blocking_rules(file_names, f"https://{host}/favicon.ico")
                    self.assertTrue(rules, f"{host} is not blocked in {mode} mode")
                    self.assertIn(f"disconnect-block-{category}", file_names)

    def test_the_control_is_not_blocked(self):
        everything = [path.stem for path in LISTS.glob("disconnect-*.json")]
        for host, category in hosts():
            if category == "control":
                self.assertEqual(blocking_rules(everything, f"https://{host}/favicon.ico"), [])

    def test_the_page_reads_the_host_file(self):
        page = (PAGES / "trackers.html").read_text()
        self.assertIn('fetch("trackers.txt"', page)
        self.assertNotIn("<script src", page)


if __name__ == "__main__":
    unittest.main()
