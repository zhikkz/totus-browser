#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Checks, in the log of test_proxy.py, the requests the app made for a tab in the proxy scenario.

The scenario opens http://requests.totus.test/ through the proxy, then saves and copies its image, downloads its file,
opens its Wallet pass and, last, loads its original HTML in the developer tools. The file and the pass are links: the
web view asks for each once, and the app's download starts from a copy of that request, headers included, so every
later request for them is the app's. For the image and the page, the app's requests are those that accept */*
(URLSession's default), while the web view names the types it wants. The page's responses set a cookie named after
the file and the number of the request (totus-image-2 on the second request for the image). This checks that:

- the app asked for the image twice (saving, copying), and for the file, the pass and the page at least once: those
  requests went through the proxy, the only place that name can be reached;
- each of the app's requests for the image, the file and the pass, and the original HTML, carried the cookie the page
  set (totus-page-1), as the web view's requests do. The site icon fetcher reads the page too, without the tab's
  cookies, so the original HTML is the app's request for the page that carried the most cookies;
- the original HTML carried a cookie set on one of the app's own requests for the image, the file and the pass: the
  app wrote the cookies of its responses back to the tab.

Exits 1 and prints FAIL lines when one of these is missing.
"""

import argparse
import re
import sys

HOST = "requests.totus.test"
LINE = re.compile(r"\bPAGE " + re.escape(HOST) + r"(?P<path>/\S*) accept=(?P<accept>\S+) cookies=(?P<cookies>\S+)")
APP_ACCEPT = "*/*"
PAGE_COOKIE = "totus-page-1"
# The links: the web view's navigation is the first request for them, and the app's are the later ones.
LINKS = {"/download.bin", "/pass.pkpass"}
# path: (cookie name, how many requests the app makes at least)
FILES = {
    "/image.png": ("image", 2),
    "/download.bin": ("download", 1),
    "/pass.pkpass": ("pass", 1),
    "/": ("page", 1),
}


class Request:
    def __init__(self, path, number, by_app, cookies):
        self.path = path
        self.number = number
        self.by_app = by_app
        self.cookies = cookies


def requests(lines):
    """The requests for the page's files, in order, numbered for each file as the proxy numbers them."""
    found = []
    counts = {}
    for line in lines:
        match = LINE.search(line)
        if not match:
            continue
        path = match["path"].split("?", 1)[0]
        counts[path] = counts.get(path, 0) + 1
        cookies = set() if match["cookies"] == "-" else set(match["cookies"].split(","))
        by_app = counts[path] > 1 if path in LINKS else match["accept"] == APP_ACCEPT
        found.append(Request(path, counts[path], by_app, cookies))
    return found


def original_html(found):
    """The app's request for the page that carried the most cookies, or None."""
    pages = [request for request in found if request.path == "/" and request.by_app]
    return max(pages, key=lambda request: len(request.cookies), default=None)


def problems(found):
    result = []
    for path, (name, count) in FILES.items():
        by_app = [request for request in found if request.path == path and request.by_app]
        if len(by_app) < count:
            result.append(f"the app asked for {path} {len(by_app)} times, not {count}: a request it makes for the tab "
                          "did not reach the proxy")
            continue
        checked = [original_html(found)] if path == "/" else by_app
        missing = sum(1 for request in checked if PAGE_COOKIE not in request.cookies)
        if missing:
            result.append(f"{missing} of the app's requests for {path} did not carry the tab's cookie {PAGE_COOKIE}")
    original = original_html(found)
    if original:
        for path, (name, _) in FILES.items():
            if path == "/":
                continue
            set_by_app = {f"totus-{name}-{request.number}" for request in found
                          if request.path == path and request.by_app}
            if not set_by_app & original.cookies:
                result.append(f"the original HTML did not carry a cookie set on the app's request for {path}: the app "
                              "did not write the cookies of its responses back to the tab")
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log", help="the log of test_proxy.py")
    args = parser.parse_args(argv)
    with open(args.log, encoding="utf-8", errors="replace") as file:
        found = requests(file)
    for request in found:
        who = "app" if request.by_app else "web view"
        print(f"{request.path} #{request.number} ({who}): {', '.join(sorted(request.cookies)) or 'no cookies'}")
    failures = problems(found)
    for failure in failures:
        print(f"FAIL: {failure}")
    if not failures:
        print("OK: the app's requests for the tab went through the proxy with its cookies, and kept the ones set")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
