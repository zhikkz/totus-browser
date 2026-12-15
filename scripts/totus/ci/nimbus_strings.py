# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Check that the text of the Nimbus feature defaults (the onboarding cards, messages, surveys) has strings in
English and in Simplified Chinese.

Usage: nimbus_strings.py [--root firefox-ios]

With Nimbus disabled, Totus reads each feature's defaults from nimbus-features/, where text is a `Table/Key` reference
into the string tables. A reference with no English string shows its table and key in every language: that is an
error. One with English but no Chinese string shows English when the device is set to Chinese: that is listed, but
is not an error, since upstream's translators add those strings.
"""

import argparse
import re
import sys
from pathlib import Path

ENGLISH = ("en-US", "en")
CHINESE = ("zh-CN",)
STRING_FOLDERS = ("Shared/Supporting Files", "Shared")
REFERENCE = re.compile(r"^\s*(?:-\s*)?[\w-]+:\s*\"?([A-Za-z][A-Za-z ]*)/([A-Za-z0-9_.-]+)\"?\s*$")
ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', re.M)


def references(features):
    """`{(table, key): sorted file names}` for each `Table/Key` text in the feature files, comments left out."""
    found = {}
    for path in sorted(features.rglob("*.yaml")):
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.lstrip().startswith("#"):
                continue
            match = REFERENCE.match(line)
            if match:
                found.setdefault((match.group(1), match.group(2)), set()).add(path.name)
    return {reference: sorted(files) for reference, files in found.items()}


def read_strings(path):
    raw = path.read_bytes()
    text = raw.decode("utf-16") if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else raw.decode("utf-8-sig")
    return dict(ENTRY.findall(text))


def table(root, languages, name):
    """The entries of the string table `name` in the first of `languages` that has them, from every folder."""
    entries = {}
    for language in reversed(languages):
        for folder in STRING_FOLDERS:
            path = root / folder / f"{language}.lproj" / f"{name}.strings"
            if path.exists():
                entries.update(read_strings(path))
    return entries


def check(root):
    """`(missing English, missing Chinese)`: lists of `(table, key, files)` for the references to known tables."""
    found = references(root / "nimbus-features")
    english, chinese = {}, {}
    missing_english, missing_chinese = [], []
    for (name, key), files in sorted(found.items()):
        if name not in english:
            english[name] = table(root, ENGLISH, name)
            chinese[name] = table(root, CHINESE, name)
        if not english[name] and not chinese[name]:
            continue
        if key not in english[name]:
            missing_english.append((name, key, files))
        elif key not in chinese[name]:
            missing_chinese.append((name, key, files))
    return found, missing_english, missing_chinese


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[3] / "firefox-ios")
    args = parser.parse_args(argv[1:])
    found, missing_english, missing_chinese = check(args.root)
    print(f"Checked {len(found)} text references in the Nimbus feature defaults")
    for name, key, files in missing_chinese:
        print(f"No Chinese string, shows English: {name}/{key} ({', '.join(files)})")
    for name, key, files in missing_english:
        print(f"::error title=Nimbus text without a string::{name}/{key} ({', '.join(files)}) has no English "
              "string: the app shows its table and key")
    return 1 if missing_english or not found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
