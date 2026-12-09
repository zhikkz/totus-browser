#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Vendors Eruda, the in-page developer console, into the app.

Downloads the pinned npm release, checks it against the integrity hash npm published, and writes
eruda.js with two changes:
- Eruda's "Load … Plugin" snippets fetch scripts from a CDN, and Totus never loads scripts from a remote
  address, so the loader is disabled and its address removed. The app also removes those snippets when it
  starts Eruda.
- licia's Class tries `new Function` to give each class a named constructor, and falls back to an unnamed
  one. On sites whose Content Security Policy forbids eval, every try is reported to the site as a
  violation, so the fallback is always used.

To update: set VERSION and INTEGRITY from `https://registry.npmjs.org/eruda/<version>`, run the script, check
the bundled packages' licences (the script lists them from the source map), and update the version and
SHA-256 in THIRD_PARTY_NOTICES.md and the DevTools/Eruda-LICENSE.md file.

Usage: update_eruda.py [--tarball FILE] [--output FILE]
"""

import argparse
import base64
import collections
import hashlib
import io
import json
import re
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION = "3.4.3"
INTEGRITY = "sha512-J2TsF4dXSspOXev5bJ6mljv0dRrxj21wklrDzbvPmYaEmVoC+2psylyRi70nUPFh1mTQfIBsSusUtAMZtUN+/w=="
OUTPUT = ROOT / "firefox-ios/Client/Totus/Resources/DevTools/eruda.min.js"
HEADER = "/* Totus: Eruda's plugin loader and named classes are disabled, see scripts/totus/update_eruda.py */\n"

LOADER = re.compile(r"if\(!window\[(\w+)\]\)\{var (\w+)=location\.protocol;")
NAMED_CLASS = re.compile(r'if\(!\w+\)try\{(\w+)=new Function\("toArr",')
PLUGIN_ADDRESS = '"//cdn.jsdelivr.net/npm/eruda-"'
DISABLED_ADDRESS = '"//plugins.invalid/eruda-"'
REMOTE_ADDRESS = re.compile(r"""["'](?:https?:)?//(?!www\.w3\.org/)[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+[^"']*["']""")
# Links in Eruda's Info panel that the user may tap; nothing loads them on its own.
LINKS = {'"https://opencollective.com/eruda"', '"https://ko-fi.com/surunzi"', '"https://surunzi.com/wechatpay.html"',
         '"https://eruda.liriliri.io"'}


def tarball_url(version=VERSION):
    return f"https://registry.npmjs.org/eruda/-/eruda-{version}.tgz"


def integrity(data):
    return "sha512-" + base64.b64encode(hashlib.sha512(data).digest()).decode()


def read_package(data):
    """Returns (package.json, eruda.js text, source map or None) from an npm tarball."""
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        def read(name):
            member = archive.getmember(f"package/{name}")
            return archive.extractfile(member).read()
        names = set(archive.getnames())
        package = json.loads(read("package.json"))
        script = read("eruda.js").decode("utf-8")
        source_map = json.loads(read("eruda.js.map")) if "package/eruda.js.map" in names else None
    return package, script, source_map


def disable_plugin_loader(script):
    """Turns the plugin loader into a no-op and drops its CDN address; fails if Eruda changed it."""
    matches = list(LOADER.finditer(script))
    if len(matches) != 1 or script.count(PLUGIN_ADDRESS) != 1:
        raise ValueError(f"expected one plugin loader, found {len(matches)} and "
                         f"{script.count(PLUGIN_ADDRESS)} CDN addresses: update disable_plugin_loader")
    match = matches[0]
    if not 0 < script.index(PLUGIN_ADDRESS) - match.end() < 200:
        raise ValueError("the CDN address is not inside the plugin loader: update disable_plugin_loader")
    script = script[:match.start()] + f"if(!1){{var {match.group(2)}=location.protocol;" + script[match.end():]
    script = script.replace(PLUGIN_ADDRESS, DISABLED_ADDRESS)
    unexpected = set(REMOTE_ADDRESS.findall(script)) - LINKS - {DISABLED_ADDRESS}
    if unexpected:
        raise ValueError(f"remote addresses left in Eruda: {sorted(unexpected)}")
    return script


def disable_named_classes(script):
    """Makes licia's Class skip `new Function`; fails if licia changed it."""
    script, count = NAMED_CLASS.subn(lambda match: f'if(!1)try{{{match.group(1)}=new Function("toArr",', script)
    if count != 1:
        raise ValueError(f"expected one named class constructor, found {count}: update disable_named_classes")
    return script


def patch(script):
    return HEADER + disable_named_classes(disable_plugin_loader(script))


def bundled_packages(source_map):
    counts = collections.Counter()
    for source in (source_map or {}).get("sources", []):
        match = re.search(r"node_modules/((?:@[^/]+/)?[^/]+)", source)
        counts[match.group(1) if match else "eruda"] += 1
    return sorted(counts)


def fetch(url):
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read()


def main(argv=None, get=fetch):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tarball", type=Path, help="use this npm tarball instead of downloading it")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args(argv)

    data = args.tarball.read_bytes() if args.tarball else get(tarball_url())
    if integrity(data) != INTEGRITY:
        print(f"The tarball does not match the integrity npm published for eruda {VERSION}", file=sys.stderr)
        return 1
    package, script, source_map = read_package(data)
    if package.get("version") != VERSION or package.get("license") != "MIT":
        print(f"Unexpected package: version {package.get('version')}, licence {package.get('license')}",
              file=sys.stderr)
        return 1
    try:
        patched = patch(script)
    except ValueError as error:
        print(error, file=sys.stderr)
        return 1
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(patched, encoding="utf-8")
    digest = hashlib.sha256(patched.encode("utf-8")).hexdigest()
    print(f"Wrote {args.output} (eruda {VERSION}, SHA-256 {digest})")
    print("Bundled packages; check each licence: " + ", ".join(bundled_packages(source_map)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
