#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Checks the help links of the app against the help page.

The app opens upstream support topics through `SupportUtils.URLForTopic`, which Totus maps to sections of
docs/help.md in the `topics` table of TotusSupportUtils.swift. This fails when:
- the code links to a topic the table does not list (each topic must open a section or, explicitly, the top)
- the table lists a topic the code no longer uses
- a section in the table has no anchor in the help page
- an anchor in the table or the help page names Firefox or Mozilla
- the help page's contents link to a missing anchor, or an anchor is there twice

Usage: help_links.py
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
HELP_PAGE = ROOT / "docs" / "help.md"
SUPPORT_UTILS = ROOT / "BrowserKit" / "Sources" / "Shared" / "TotusSupportUtils.swift"
SOURCES = (ROOT / "firefox-ios", ROOT / "BrowserKit" / "Sources")
UPSTREAM_SUPPORT_UTILS = ROOT / "BrowserKit" / "Sources" / "Shared" / "SupportUtils.swift"

CALL = re.compile(r'(?<!func )\bURLForTopic\(\s*(?:"([^"]*)"|([A-Za-z_][\w.]*))')
TABLE = re.compile(r"static let topics: \[String: HelpPageSection\] = \[(.*?)\n\s*\]", re.S)
ENTRY = re.compile(r'"([^"]+)":\s*\.(?:anchor\("([^"]+)"\)|(top))')
ANCHOR = re.compile(r'<a id="([^"]+)"></a>')
CONTENTS_LINK = re.compile(r"\]\(#([^)]+)\)")
BRAND = re.compile(r"(?i)firefox|mozilla")


def is_test(path):
    return any(part.endswith(("Tests", "-tests", "UITests")) for part in path.parts)


def swift_sources(roots=SOURCES):
    for root in roots:
        for path in sorted(root.rglob("*.swift")):
            if not is_test(path.relative_to(root)) and path != UPSTREAM_SUPPORT_UTILS:
                yield path


def constant(name, texts):
    """The string a `let`/`var` named `name` is set to, if exactly one value is found."""
    pattern = re.compile(r"\b(?:let|var)\s+" + re.escape(name) + r'\s*(?::\s*String)?\s*=\s*"([^"]*)"')
    values = {value for text in texts for value in pattern.findall(text)}
    return values.pop() if len(values) == 1 else None


def topics_in_code(files):
    """Returns ({topic: [file]}, [problem]) for every URLForTopic call in the given {path: text}."""
    topics, problems = {}, []
    for path, text in files.items():
        for literal, name in CALL.findall(text):
            topic = literal or constant(name.split(".")[-1], files.values())
            if topic is None:
                problems.append(f"{path}: cannot resolve the topic {name}; use a string literal or a String constant")
                continue
            topics.setdefault(topic, []).append(str(path))
    return topics, problems


def table(swift):
    """{topic: anchor or None for the top of the page} from TotusSupportUtils.swift."""
    block = TABLE.search(swift)
    if not block:
        return {}
    return {topic: anchor or None for topic, anchor, _ in ENTRY.findall(block.group(1))}


def anchors(markdown):
    return ANCHOR.findall(markdown)


def problems(code_topics, mapping, markdown):
    found = []
    page_anchors = anchors(markdown)
    for topic in sorted(set(code_topics) - set(mapping)):
        found.append(f"{topic}: used in {', '.join(sorted(set(code_topics[topic])))} but missing from the topics table")
    for topic in sorted(set(mapping) - set(code_topics)):
        found.append(f"{topic}: in the topics table but no longer used in the code")
    for topic, anchor in sorted(mapping.items()):
        if anchor is None:
            continue
        if anchor not in page_anchors:
            found.append(f"{topic}: the help page has no anchor #{anchor}")
    for anchor in sorted(set(filter(None, mapping.values())) | set(page_anchors)):
        if BRAND.search(anchor):
            found.append(f"#{anchor}: anchors must not name Firefox or Mozilla")
    for anchor in sorted({a for a in page_anchors if page_anchors.count(a) > 1}):
        found.append(f"#{anchor}: the help page has this anchor more than once")
    for link in sorted(set(CONTENTS_LINK.findall(markdown)) - set(page_anchors)):
        found.append(f"#{link}: the help page links to an anchor it does not have")
    return found


def main():
    files = {path.relative_to(ROOT): path.read_text(encoding="utf-8", errors="replace") for path in swift_sources()}
    code_topics, found = topics_in_code(files)
    found += problems(code_topics, table(SUPPORT_UTILS.read_text(encoding="utf-8")),
                      HELP_PAGE.read_text(encoding="utf-8"))
    for problem in found:
        print(problem)
    if found:
        print(f"\nFAIL: {len(found)} problems with the help links")
        return 1
    print(f"OK: {len(code_topics)} help topics, all mapped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
