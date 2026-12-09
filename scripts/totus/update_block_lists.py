#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Downloads the content blocking lists that ship in Totus.

The app never fetches these lists at runtime. Run this before every release (the "Totus update block
lists" workflow does it and commits the result). Each list stays next to its own licence:

  disconnect-block-*.json  Disconnect, CC BY-NC-SA 4.0, in upstream's folder with LICENSE.md
  ad-block.json            EasyList, GPL-3.0+ or CC BY-SA 3.0+, in firefox-ios/Client/Totus/BlockLists/EasyList

A list whose name matches no licence entry below stops the script: check its licence, then add it.

Usage: update_block_lists.py [--check] [--summary FILE]
  --check         change nothing; exit 1 if a shipped list differs from the server, 2 if it cannot tell
  --summary FILE  append a Markdown table of the lists to FILE, e.g. $GITHUB_STEP_SUMMARY
"""

import argparse
import fnmatch
import hashlib
import json
import os
import sys
import tempfile
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVER = "https://firefox.settings.services.mozilla.com/v1"
RECORDS = "/buckets/main/collections/tracking-protection-lists-ios/records"
UPSTREAM_DIR = "firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios"
EASYLIST_DIR = "firefox-ios/Client/Totus/BlockLists/EasyList"


@dataclass(frozen=True)
class Destination:
    pattern: str
    directory: str
    licence: str


DESTINATIONS = (
    Destination("disconnect-block-*", UPSTREAM_DIR, "Disconnect, CC BY-NC-SA 4.0"),
    Destination("ad-block", EASYLIST_DIR, "EasyList, GPL-3.0-or-later or CC BY-SA 3.0 or later"),
)


@dataclass(frozen=True)
class RemoteList:
    name: str
    url: str
    sha256: str
    size: int
    path: Path
    licence: str


class FetchError(Exception):
    pass


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "totus-block-lists"})
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            return response.read()
    except (urllib.error.URLError, OSError) as error:
        raise FetchError(f"{url}: {error}") from error


def fetch_json(url, get):
    try:
        return json.loads(get(url))
    except ValueError as error:
        raise FetchError(f"{url}: not JSON ({error})") from error


def destination(name):
    return next((d for d in DESTINATIONS if fnmatch.fnmatchcase(name, d.pattern)), None)


def remote_lists(root, get=fetch, server=SERVER):
    """Returns the lists on the server and the problems that need a person."""
    try:
        base_url = fetch_json(server + "/", get)["capabilities"]["attachments"]["base_url"]
        records = fetch_json(server + RECORDS, get)["data"]
    except (KeyError, TypeError) as error:
        raise FetchError(f"{server}: unexpected response ({error!r})") from error

    lists, problems = [], []
    for record in sorted(records, key=lambda r: r.get("name", "")):
        attachment = record.get("attachment")
        name = record.get("name")
        if not attachment or not name:
            continue
        target = destination(name)
        if target is None:
            problems.append(f"{name}: new list with no licence entry; check its licence and add it to DESTINATIONS")
            continue
        if attachment.get("mimetype") != "application/json":
            problems.append(f"{name}: unexpected type {attachment.get('mimetype')}")
            continue
        lists.append(RemoteList(
            name=name,
            url=base_url.rstrip("/") + "/" + attachment["location"].lstrip("/"),
            sha256=attachment["hash"],
            size=attachment["size"],
            path=root / target.directory / f"{name}.json",
            licence=target.licence,
        ))

    on_server = {item.name for item in lists}
    for target in DESTINATIONS:
        for path in sorted((root / target.directory).glob(target.pattern + ".json")):
            if path.stem not in on_server:
                problems.append(f"{path.relative_to(root)}: no longer on the server")
    return lists, problems


def sha256(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()
    except FileNotFoundError:
        return None


def out_of_date(lists):
    return [item for item in lists if sha256(item.path) != item.sha256]


def download(item, get=fetch):
    data = get(item.url)
    if len(data) != item.size or hashlib.sha256(data).hexdigest() != item.sha256:
        raise FetchError(f"{item.url}: size or SHA-256 does not match the record")
    try:
        if not isinstance(json.loads(data), list):
            raise ValueError("not a list of rules")
    except ValueError as error:
        raise FetchError(f"{item.url}: not a content blocking list ({error})") from error
    item.path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=item.path.parent, delete=False) as temporary:
        temporary.write(data)
    os.chmod(temporary.name, 0o644)
    os.replace(temporary.name, item.path)


def summary_table(lists, root, status):
    lines = ["| List | Licence | File | Status |", "| --- | --- | --- | --- |"]
    for item in lists:
        lines.append(f"| {item.name} | {item.licence} | `{item.path.relative_to(root)}` | {status(item)} |")
    return "\n".join(lines) + "\n"


def main(argv=None, root=ROOT, get=fetch, server=SERVER):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--summary", type=Path)
    args = parser.parse_args(argv)

    try:
        lists, problems = remote_lists(root, get, server)
        stale = out_of_date(lists)
        if not args.check:
            for item in stale:
                download(item, get)
                print(f"Updated {item.path.relative_to(root)}")
    except FetchError as error:
        print(f"Could not check the block lists: {error}", file=sys.stderr)
        return 2

    stale_names = {item.name for item in stale}
    if args.check:
        for item in stale:
            print(f"Out of date: {item.path.relative_to(root)}")
    elif not stale:
        print("All block lists are current")
    for problem in problems:
        print(f"Problem: {problem}", file=sys.stderr)

    if args.summary:
        def status(item):
            if item.name not in stale_names:
                return "current"
            return "out of date" if args.check else "updated"
        with args.summary.open("a", encoding="utf-8") as summary:
            summary.write("### Block lists\n\n" + summary_table(lists, root, status))
            summary.writelines(f"\n- Problem: {problem}" for problem in problems)
            summary.write("\n")

    if problems or (args.check and stale):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
