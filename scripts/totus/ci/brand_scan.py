#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Fails if user-visible text in a built app still names Firefox or Mozilla.

Checks, in the app and every extension and resource bundle inside it:
- every value of .strings and .stringsdict files (InfoPlist.strings included)
- the user-visible keys of the Info.plist of the app and its extensions (a framework's or
  resource bundle's name is never shown)
- the text in compiled nibs and storyboards
- the visible text of HTML pages; in Licenses.html only the headings, because licence texts
  must keep their own wording ("Mozilla Public License", copyright lines)

Brand names inside URLs and domains are allowed, as in rebrand_strings.py. Text compiled into
code is not checked here; strings shown in the UI come from the localized files.

With --docs, checks the Markdown files of a docs folder instead:
- in every file, the explicit anchors (<a id="...">), which show in the address bar
- in the pages the app opens (APP_PAGES), all text outside URLs and code, except paragraphs that say
  Totus is not affiliated with Mozilla
The other docs describe the upstream code for developers and have to name it, so only their anchors
are checked.

Usage: brand_scan.py PATH [--exclude DIR ...]
       brand_scan.py --docs DIR
  PATH            an .app, an .ipa or a directory
  --exclude DIR   skip every folder named DIR, e.g. test-fixtures in debug builds
  --docs DIR      a docs folder, e.g. docs
"""

import argparse
import html
import plistlib
import re
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from rebrand_strings import STRINGS_LINE, remaining  # noqa: E402

LICENSES_PAGE = "Licenses.html"
NON_UI_BUNDLES = (".framework", ".bundle")
INFO_PLIST_KEYS = {"CFBundleDisplayName", "CFBundleName", "CFBundleSpokenName",
                   "UIApplicationShortcutItemTitle", "UIApplicationShortcutItemSubtitle"}
INVISIBLE_HTML = re.compile(r"(?is)<script\b.*?</script>|<style\b.*?</style>|<!--.*?-->")
HEADINGS = re.compile(r"(?is)<(title|h[1-6])\b[^>]*>(.*?)</\1>")
TAG = re.compile(r"(?s)<[^>]*>")
NIB_TEXT = re.compile(rb"[^\x00-\x08\x0e-\x1f]{4,}")
APP_PAGES = {"help.md"}
DISCLAIMERS = ("与 Mozilla 无关联", "not affiliated with Mozilla")
MD_ANCHOR = re.compile(r'<a\s+(?:id|name)="([^"]*)"')
MD_HIDDEN = re.compile(r"(?s)```.*?```|`[^`\n]*`|<!--.*?-->|\]\([^)]*\)|<[^>]*>|https?://\S+")


def plist_values(value):
    """Yields every string inside a property list value, skipping dictionary keys."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for item in value.values():
            yield from plist_values(item)
    elif isinstance(value, list):
        for item in value:
            yield from plist_values(item)


def decode_text(data):
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        return data.decode("utf-16")
    return data.decode("utf-8-sig", "replace")


def strings_file_values(data):
    try:
        return list(plist_values(plistlib.loads(data)))
    except (plistlib.InvalidFileException, ValueError):
        return [match.group(3) for match in STRINGS_LINE.finditer(decode_text(data))]


def info_plist_values(data):
    def visible(value):
        if isinstance(value, dict):
            for key, item in value.items():
                if key in INFO_PLIST_KEYS or key.endswith("UsageDescription"):
                    yield from plist_values(item)
                else:
                    yield from visible(item)
        elif isinstance(value, list):
            for item in value:
                yield from visible(item)

    try:
        return list(visible(plistlib.loads(data)))
    except (plistlib.InvalidFileException, ValueError):
        return []


def html_values(data, headings_only):
    text = INVISIBLE_HTML.sub(" ", decode_text(data))
    if headings_only:
        parts = [match.group(2) for match in HEADINGS.finditer(text)]
    else:
        parts = [text]
    lines = (line.strip() for part in parts for line in html.unescape(TAG.sub("\n", part)).splitlines())
    return [line for line in lines if line]


def nib_values(data):
    return [run.decode("utf-8", "ignore") for run in NIB_TEXT.findall(data)]


def reader_for(path):
    """Returns the function that extracts user-visible values from this file, or None."""
    name = path.name
    if name.endswith((".strings", ".stringsdict")):
        return strings_file_values
    if name == "Info.plist":
        return None if path.parent.name.endswith(NON_UI_BUNDLES) else info_plist_values
    if name.endswith((".html", ".htm")):
        return lambda data: html_values(data, headings_only=name == LICENSES_PAGE)
    if name.endswith(".nib") or path.parent.name.endswith(".nib"):
        return nib_values
    return None


def scan(root, excluded=()):
    """Returns (relative path, value) for every user-visible value that names a brand."""
    findings = []
    for path in sorted(root.rglob("*")):
        reader = reader_for(path)
        if reader is None or not path.is_file() or path.is_symlink():
            continue
        if set(excluded).intersection(path.relative_to(root).parts[:-1]):
            continue
        for value in reader(path.read_bytes()):
            if remaining(value):
                findings.append((str(path.relative_to(root)), value))
    return findings


def markdown_findings(text, app_page):
    findings = [f"anchor #{anchor}" for anchor in MD_ANCHOR.findall(text) if remaining(anchor)]
    if app_page:
        for paragraph in re.split(r"\n\s*\n", MD_HIDDEN.sub(" ", text)):
            if any(disclaimer in paragraph for disclaimer in DISCLAIMERS):
                continue
            findings += [line.strip() for line in paragraph.splitlines() if remaining(line)]
    return findings


def scan_docs(docs):
    """Returns (relative path, value) for every brand name the docs folder shows to users."""
    findings = []
    for path in sorted(docs.rglob("*.md")):
        relative = path.relative_to(docs)
        app_page = str(relative) in APP_PAGES
        for value in markdown_findings(path.read_text(encoding="utf-8"), app_page):
            findings.append((str(Path(docs.name) / relative), value))
    return findings


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("path", nargs="?")
    parser.add_argument("--exclude", action="append", default=[])
    parser.add_argument("--docs")
    args = parser.parse_args(argv)
    if bool(args.path) == bool(args.docs):
        parser.error("give either PATH or --docs DIR")
    if args.docs:
        findings = scan_docs(Path(args.docs))
    else:
        target = Path(args.path)
        with tempfile.TemporaryDirectory() as temporary:
            if target.suffix == ".ipa":
                with zipfile.ZipFile(target) as archive:
                    archive.extractall(temporary)
                target = Path(temporary)
            findings = scan(target, args.exclude)

    for path, value in findings:
        print(f"{path}: {value[:200]!r}")
    if findings:
        print(f"\nFAIL: {len(findings)} user-visible values name Firefox or Mozilla")
        return 1
    print("OK: no brand names in user-visible text")
    return 0


if __name__ == "__main__":
    sys.exit(main())
