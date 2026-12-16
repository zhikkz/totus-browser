# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Adds a release to the AltStore source (altstore/source.json).

The release workflow runs this for a tag vX.Y.Z once the release is published, then commits the file. Prereleases
(tags with a "-") are not added: the source offers only releases. A version that is already listed is replaced, so
running it again for the same tag changes nothing else. Versions are kept newest first.
"""

import argparse
import json
import re
import sys
from pathlib import Path

TAG = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
SHA256 = re.compile(r"^[0-9a-f]{64}$")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MIN_OS_VERSION = "18.4"


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def release_entry(tag, ipa_name, size, sha256, build, date, repo):
    """The source's entry for one release. Raises ValueError for a prerelease or a malformed value."""
    if not TAG.match(tag):
        raise ValueError(f"{tag} is not a release tag like v1.2.3")
    if not SHA256.match(sha256):
        raise ValueError("the SHA-256 must be 64 lowercase hexadecimal digits")
    if not DATE.match(date):
        raise ValueError("the date must be YYYY-MM-DD")
    if size <= 0 or not str(build).isdigit():
        raise ValueError("the size and build number must be positive numbers")
    if "/" in ipa_name or not ipa_name.endswith(".ipa"):
        raise ValueError("the IPA must be a file name ending in .ipa")
    return {
        "version": tag[1:],
        "buildVersion": str(build),
        "date": date,
        "localizedDescription": f"更新内容 / What's new: https://github.com/{repo}/blob/{tag}/CHANGELOG.md",
        "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/{ipa_name}",
        "size": size,
        "sha256": sha256,
        "minOSVersion": MIN_OS_VERSION,
    }


def add_release(source, entry):
    """`source` with `entry` in its only app's versions, replacing the same version, newest first."""
    apps = source.get("apps", [])
    if len(apps) != 1:
        raise ValueError("the source must list exactly one app")
    versions = [item for item in apps[0].get("versions", []) if item.get("version") != entry["version"]]
    versions.append(entry)
    versions.sort(key=lambda item: version_key(item["version"]), reverse=True)
    apps[0]["versions"] = versions
    return source


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("altstore/source.json"))
    parser.add_argument("--tag", required=True)
    parser.add_argument("--ipa", type=Path, required=True, help="the published IPA, for its name and size")
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--date", required=True)
    parser.add_argument("--repo", required=True)
    args = parser.parse_args(argv)

    try:
        entry = release_entry(args.tag, args.ipa.name, args.ipa.stat().st_size, args.sha256.lower(), args.build,
                              args.date, args.repo)
        source = add_release(json.loads(args.source.read_text(encoding="utf-8")), entry)
    except (OSError, ValueError) as error:
        print(f"::error title=AltStore source::{error}")
        return 1
    args.source.write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Added {entry['version']} ({entry['buildVersion']}) to {args.source}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
