#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Patches the app's and the share extension's Info.plist for Totus.

Client: removes ad attribution, push, the Focus/Klar app queries and Mozilla wording.
Both: the version is Totus's own (`TOTUS_VERSION`, build `TOTUS_BUILD_NUMBER`); the client keeps upstream's
`APP_VERSION` as `TotusUpstreamVersion`.

Text-based so the files keep their upstream formatting. Idempotent.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLIENT_PLIST = ROOT / "firefox-ios/Client/Info.plist"
SHARE_PLIST = ROOT / "firefox-ios/Extensions/ShareTo/Info.plist"

REMOVED_KEYS = [
    "AttributionCopyEndpoint",
    "NSAdvertisingAttributionReportEndpoint",
    "SKAdNetworkItems",
]
REMOVED_BACKGROUND_MODES = ["remote-notification"]
REMOVED_QUERY_SCHEMES = ["firefox-focus", "firefox-klar"]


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


def remove_query_schemes(text):
    match = re.search(r"\t<key>LSApplicationQueriesSchemes</key>\n\t<array>\n(.*?)\t</array>\n", text, re.S)
    if not match:
        return text
    body = match.group(1)
    for scheme in REMOVED_QUERY_SCHEMES:
        body = body.replace(f"\t\t<string>{scheme}</string>\n", "")
    return text[:match.start(1)] + body + text[match.end(1):]


def set_totus_version(text, keep_upstream_version):
    """Makes the bundle version Totus's; optionally records upstream's version as `TotusUpstreamVersion`."""
    upstream = "\t<key>CFBundleShortVersionString</key>\n\t<string>$(APP_VERSION)</string>\n"
    totus = "\t<key>CFBundleShortVersionString</key>\n\t<string>$(TOTUS_VERSION)</string>\n"
    if keep_upstream_version:
        totus += "\t<key>TotusUpstreamVersion</key>\n\t<string>$(APP_VERSION)</string>\n"
    text = text.replace(upstream, totus)
    return re.sub(r"(\t<key>CFBundleVersion</key>\n\t<string>)[^<]*(</string>)", r"\g<1>$(TOTUS_BUILD_NUMBER)\2", text)


def rebrand_usage_descriptions(text):
    def fix(match):
        return match.group(1) + match.group(2).replace("Firefox", "Totus")
    return re.sub(r"(\t<key>NS\w+UsageDescription</key>\n\t<string>)([^<]*)", fix, text)


def patch_client(text):
    for key in REMOVED_KEYS:
        text = remove_top_level_key(text, key)
    text = remove_background_modes(text)
    text = remove_query_schemes(text)
    text = set_totus_version(text, keep_upstream_version=True)
    return rebrand_usage_descriptions(text)


def patch_share_extension(text):
    return set_totus_version(text, keep_upstream_version=False)


def main():
    for path, patch in ((CLIENT_PLIST, patch_client), (SHARE_PLIST, patch_share_extension)):
        original = path.read_text(encoding="utf-8")
        text = patch(original)
        if text != original:
            path.write_text(text, encoding="utf-8")
            print(f"patched {path.relative_to(ROOT)}")
        else:
            print(f"{path.relative_to(ROOT)} already patched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
