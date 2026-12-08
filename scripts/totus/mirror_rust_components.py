#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Mirrors the prebuilt Rust components (application-services) to this repository's releases.

Steps: read the upstream url and checksum from MozillaRustComponents/Package.swift, download each
archive, check its SHA-256 against the checksum, upload it to a GitHub release, then point the url
at the mirror. The checksum never changes, so SwiftPM still verifies the exact upstream archive.

Usage:
  mirror_rust_components.py upload    download, verify and upload (needs gh and GH_TOKEN)
  mirror_rust_components.py rewrite   point Package.swift at the mirror (the release must exist)
  mirror_rust_components.py all       upload, then rewrite
  mirror_rust_components.py show      print what Package.swift references

Run it again after every upstream merge that changes Package.swift.
"""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "MozillaRustComponents/Package.swift"
DEFAULT_REPO = "zhikkz/totus-browser"
SOURCE_REPO = "https://github.com/mozilla/application-services"
TASKCLUSTER = "https://firefox-ci-tc.services.mozilla.com"
# (url variable, checksum variable) pairs in Package.swift
VARIABLES = [("url", "checksum"), ("focusUrl", "focusChecksum")]


@dataclass
class Artifact:
    url_var: str
    url: str
    checksum: str
    version: str

    @property
    def file_name(self):
        return Path(self.url.split("?")[0]).name

    @property
    def asset_name(self):
        stem = self.file_name.removesuffix(".xcframework.zip")
        return f"{stem}-{self.version}.xcframework.zip"


def repo():
    return os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO)


def release_tag(version):
    return f"rust-components-{version}"


def mirror_url(artifact):
    return f"https://github.com/{repo()}/releases/download/{release_tag(artifact.version)}/{artifact.asset_name}"


def is_mirror(url):
    return url.startswith(f"https://github.com/{repo()}/releases/download/")


def read_package(text):
    def value(name):
        match = re.search(r'^let %s = "([^"]+)"$' % re.escape(name), text, re.M)
        if not match:
            raise SystemExit(f"{PACKAGE}: no `let {name} = \"...\"` line")
        return match.group(1)

    version = value("version")
    return [Artifact(url_var, value(url_var), value(checksum_var), version) for url_var, checksum_var in VARIABLES]


def taskcluster_revision(artifact):
    """Finds the application-services commit an index URL was built from, if Taskcluster says."""
    match = re.match(re.escape(TASKCLUSTER) + r"/api/index/v1/task/([^/]+)/artifacts/", artifact.url)
    if not match:
        return None
    try:
        with urllib.request.urlopen(f"{TASKCLUSTER}/api/index/v1/task/{match.group(1)}", timeout=60) as response:
            task_id = json.load(response)["taskId"]
        with urllib.request.urlopen(f"{TASKCLUSTER}/api/queue/v1/task/{task_id}", timeout=60) as response:
            task = json.load(response)
    except (OSError, KeyError, ValueError) as error:
        print(f"warning: could not read the Taskcluster task: {error}", file=sys.stderr)
        return None
    source = task.get("metadata", {}).get("source", "")
    revision = re.search(r"/([0-9a-f]{40})(/|$)", source)
    if revision:
        return revision.group(1)
    env = task.get("payload", {}).get("env", {})
    return env.get("VCS_HEAD_REV") or env.get("GECKO_HEAD_REV")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        for chunk in iter(lambda: file.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(url, destination):
    print(f"Downloading {url}")
    with urllib.request.urlopen(url, timeout=600) as response, open(destination, "wb") as file:
        while chunk := response.read(1 << 20):
            file.write(chunk)


def gh(*args, check=True):
    return subprocess.run(["gh", *args], check=check, capture_output=True, text=True)


def release_assets(tag):
    result = gh("release", "view", tag, "--repo", repo(), "--json", "assets", check=False)
    if result.returncode != 0:
        return None
    return {asset["name"] for asset in json.loads(result.stdout)["assets"]}


def upload(artifacts):
    mirrored = [is_mirror(artifact.url) for artifact in artifacts]
    if all(mirrored):
        print("Package.swift already points at the mirror; nothing to upload.")
        return
    if any(mirrored):
        raise SystemExit("Package.swift points at the mirror for some archives only; restore the upstream urls first.")
    version = artifacts[0].version
    tag = release_tag(version)
    existing = release_assets(tag)
    revision = taskcluster_revision(artifacts[0])

    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        manifest = {"application_services_version": version, "source": SOURCE_REPO,
                    "source_revision": revision, "artifacts": []}
        for artifact in artifacts:
            manifest["artifacts"].append({"name": artifact.asset_name, "upstream_url": artifact.url,
                                          "sha256": artifact.checksum})
            if existing and artifact.asset_name in existing:
                print(f"{artifact.asset_name} is already in {tag}")
                continue
            path = work / artifact.asset_name
            download(artifact.url, path)
            actual = sha256(path)
            if actual != artifact.checksum:
                raise SystemExit(f"Checksum mismatch for {artifact.url}: expected {artifact.checksum}, got {actual}")
            print(f"Checksum OK: {artifact.asset_name} {actual}")

        manifest_path = work / "manifest.json"
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
        source_line = f"{SOURCE_REPO}/commit/{revision}" if revision else f"{SOURCE_REPO} (nightly {version})"
        notes = "\n".join([
            f"Unmodified copies of the prebuilt application-services {version} Swift packages, "
            "mirrored so Totus builds do not depend on Mozilla's build servers.",
            "",
            f"Source code (MPL-2.0): {source_line}",
            "",
            "| File | SHA-256 | Original URL |",
            "| --- | --- | --- |",
            *[f"| {a.asset_name} | `{a.checksum}` | {a.url} |" for a in artifacts],
            "",
            "This is not an app release.",
        ])
        files = [str(work / a.asset_name) for a in artifacts if (work / a.asset_name).exists()]
        if existing is None:
            gh("release", "create", tag, "--repo", repo(), "--title", f"Rust components {version} (mirror)",
               "--notes", notes, "--prerelease", "--latest=false", *files, str(manifest_path))
        else:
            gh("release", "edit", tag, "--repo", repo(), "--notes", notes)
            if files:
                gh("release", "upload", tag, "--repo", repo(), *files)
            gh("release", "upload", tag, "--repo", repo(), "--clobber", str(manifest_path))
    print(f"Mirrored to https://github.com/{repo()}/releases/tag/{tag}")
    print(f"Source revision: {revision or 'unknown'}")


def rewrite(text, artifacts):
    tag = release_tag(artifacts[0].version)
    assets = release_assets(tag)
    for artifact in artifacts:
        if is_mirror(artifact.url):
            continue
        if assets is not None and artifact.asset_name not in assets:
            raise SystemExit(f"{artifact.asset_name} is not in release {tag}; run `upload` first.")
        text = re.sub(r'^let %s = "[^"]+"$' % re.escape(artifact.url_var),
                      f'let {artifact.url_var} = "{mirror_url(artifact)}"', text, count=1, flags=re.M)
    return text


def main(argv):
    command = argv[1] if len(argv) > 1 else "show"
    text = PACKAGE.read_text()
    artifacts = read_package(text)
    if command == "show":
        for artifact in artifacts:
            print(f"{artifact.url_var}: {artifact.url}\n  sha256 {artifact.checksum}\n  mirror {mirror_url(artifact)}")
    elif command in ("upload", "all"):
        upload(artifacts)
    if command in ("rewrite", "all"):
        new_text = rewrite(text, artifacts)
        if new_text != text:
            PACKAGE.write_text(new_text)
            print(f"Updated {PACKAGE.relative_to(ROOT)}")
        else:
            print("Package.swift already points at the mirror")
    elif command not in ("show", "upload"):
        raise SystemExit(__doc__)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
