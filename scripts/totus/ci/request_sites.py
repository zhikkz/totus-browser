#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Checks that every request the app sends outside its web views has been reviewed.

Web views send the pages' own requests. Everything else (search suggestions, site icons, downloads, ...)
is listed in request-sites.txt, one file per line: `path | kind | note`. Kinds:
- gated: sends through TotusNetwork, which sets the learned User-Agent and sends nothing until it is known, from
  a session TotusProfileRoutes isolated for the profile
- via PATH[, PATH]: hands its requests to the listed files, which must be gated
- off: the feature is off in Totus; the note says where it is stopped
- helper: builds sessions or declares types, and sends nothing itself
- local: reads only files in the app bundle or its container

This fails when a file that uses a request API is not listed, a listed file no longer uses one (or is
gone), a gated file does not use TotusNetwork or an isolated session, or a via target is not gated.

Usage: request_sites.py [--list FILE]
"""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
LIST = Path(__file__).resolve().parent / "request-sites.txt"
SOURCES = (ROOT / "BrowserKit" / "Sources", ROOT / "firefox-ios")
KINDS = ("gated", "via", "off", "helper", "local")

REQUEST_API = re.compile(
    r"\bURLSession\s*\("
    r"|\bURLSession\.shared\b"
    r"|\.(?:dataTask|downloadTask|uploadTask|streamTask|webSocketTask|dataTaskWith|uploadTaskWith)\s*\("
    r"|\.(?:data|download|upload|bytes)\(\s*(?:from|for):"
    r"|\bLPMetadataProvider\s*\("
    r"|\bKingfisherManager\.shared\.retrieveImage\b"
    r"|\bImageDownloader\b"
    r"|\.kf\.setImage\("
    r"|\bViaduct\.shared\b"
    r"|\bNWConnection\s*\("
    r"|\b(?:Data|String|NSData|NSString)\(\s*contentsOf(?:URL)?:"
)
GATE = re.compile(r"\bTotusNetwork\b|\.totusDataTask\(")
PROFILE_SESSION = re.compile(r"\bTotusProfileRoutes\.shared\.configure\(|\bTotusSessionSlot\b"
                   r"|\bTotusProfileRoutes\s*=\s*\.shared\b[\s\S]*\broutes\.configure\(")
BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.S)


def is_test(path):
    return any(part.endswith(("Tests", "-tests", "UITests", "TestKit")) for part in path.parts)


def code(text):
    """The text without comments, so documentation that names an API does not count."""
    text = BLOCK_COMMENT.sub("", text)
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("//"))


def request_apis(text):
    return sorted({" ".join(match.split()) for match in REQUEST_API.findall(code(text))})


def scan(sources=SOURCES, root=ROOT):
    """{path relative to root: [request API]} for the app's Swift files outside tests."""
    found = {}
    for source in sources:
        for path in sorted(source.rglob("*.swift")):
            if is_test(path.relative_to(source)):
                continue
            apis = request_apis(path.read_text(errors="replace"))
            if apis:
                found[path.relative_to(root).as_posix()] = apis
    return found


def parse_list(text):
    """Returns ({path: (kind, [via target], note)}, [problem])."""
    entries, problems = {}, []
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = [part.strip() for part in line.split("|")]
        if len(parts) != 3 or not all(parts):
            problems.append(f"line {number}: expected `path | kind | note`")
            continue
        path, kind, note = parts
        targets = []
        if kind.startswith("via "):
            targets = [target.strip() for target in kind[4:].split(",") if target.strip()]
            kind = "via"
        if kind not in KINDS or (kind == "via" and not targets):
            problems.append(f"line {number}: unknown kind {parts[1]!r}; use one of {', '.join(KINDS)}")
            continue
        if path in entries:
            problems.append(f"line {number}: {path} is listed twice")
        entries[path] = (kind, targets, note)
    return entries, problems


def problems(found, entries, read):
    """Problems with the list, given the scan and `read(path)`, which returns a listed file's text or None."""
    result = []
    for path, apis in found.items():
        if path not in entries:
            result.append(f"{path} uses {', '.join(apis)} but is not in request-sites.txt; review it and add it")
    for path, (kind, targets, _) in entries.items():
        if path not in found:
            text = read(path)
            reason = "does not exist" if text is None else "no longer uses a request API"
            result.append(f"{path} is in request-sites.txt but {reason}; remove it")
            continue
        if kind == "gated" and not GATE.search(code(read(path) or "")):
            result.append(f"{path} is listed as gated but does not send through TotusNetwork")
        if kind == "gated" and not PROFILE_SESSION.search(code(read(path) or "")):
            result.append(f"{path} is listed as gated but does not take its session from TotusProfileRoutes "
                          "or TotusSessionSlot, so it may bypass profile isolation")
        for target in targets:
            if entries.get(target, ("",))[0] != "gated":
                result.append(f"{path} sends via {target}, which is not listed as gated")
    return result


def read_file(path):
    file = ROOT / path
    return file.read_text(errors="replace") if file.is_file() else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--list", type=Path, default=LIST)
    args = parser.parse_args(argv)

    entries, errors = parse_list(args.list.read_text())
    found = scan()
    errors += problems(found, entries, read_file)
    for error in errors:
        print(f"::error title=Request site::{error}")
    if errors:
        return 1

    counts = {kind: sum(1 for entry in entries.values() if entry[0] == kind) for kind in KINDS}
    print(f"{len(found)} files can send requests outside the web views: "
          + ", ".join(f"{count} {kind}" for kind, count in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
