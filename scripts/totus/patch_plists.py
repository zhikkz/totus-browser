#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Removes ad attribution, push and Mozilla wording from firefox-ios/Client/Info.plist.

Text-based so the file keeps its upstream formatting. Idempotent.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLIENT_PLIST = ROOT / "firefox-ios/Client/Info.plist"

REMOVED_KEYS = [
    "AttributionCopyEndpoint",
    "NSAdvertisingAttributionReportEndpoint",
    "SKAdNetworkItems",
]
REMOVED_BACKGROUND_MODES = ["remote-notification"]


def remove_top_level_key(text, key):
    pattern = (
        r"\t<key>%s</key>\n"
        r"(?:\t<(?:string|integer|real|date|data)>[^\n]*\n"
        r"|\t<(?:true|false)/>\n"
        r"|\t<(array|dict)>\n.*?\n\t</\1>\n"
        r"|\t<(?:array|dict)/>\n)"
    ) % re.escape(key)
    return re.sub(pattern, "", text, flags=re.S)


def remove_background_modes(text):
    match = re.search(r"\t<key>UIBackgroundModes</key>\n\t<array>\n(.*?)\t</array>\n", text, re.S)
    if not match:
        return text
    body = match.group(1)
    for mode in REMOVED_BACKGROUND_MODES:
        body = body.replace(f"\t\t<string>{mode}</string>\n", "")
    return text[:match.start(1)] + body + text[match.end(1):]


def rebrand_usage_descriptions(text):
    def fix(match):
        return match.group(1) + match.group(2).replace("Firefox", "Totus")
    return re.sub(r"(\t<key>NS\w+UsageDescription</key>\n\t<string>)([^<]*)", fix, text)


def main():
    original = CLIENT_PLIST.read_text(encoding="utf-8")
    text = original
    for key in REMOVED_KEYS:
        text = remove_top_level_key(text, key)
    text = remove_background_modes(text)
    text = rebrand_usage_descriptions(text)
    if text != original:
        CLIENT_PLIST.write_text(text, encoding="utf-8")
        print(f"patched {CLIENT_PLIST.relative_to(ROOT)}")
    else:
        print(f"{CLIENT_PLIST.relative_to(ROOT)} already patched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
