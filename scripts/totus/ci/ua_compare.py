#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Compares the User-Agents Totus and Safari sent to ua_echo_server.py.

Usage: ua_compare.py RESULTS.json [--summary FILE]

Expected visits, each with the request header and what the page's script saw:
  iphone-safari  Safari on the iPhone simulator, opened at least twice
  iphone-totus   Totus on the iPhone simulator: the default (mobile) site first, the desktop site last
  ipad-safari    Safari on the iPad simulator (desktop site by default), opened at least twice
  ipad-totus     Totus on the iPad simulator: the default (desktop) site first, the mobile site last
  mac-safari     Safari on the Mac running the simulators (optional)
Totus's visits in between are reloads (the app reloads tabs once its content blockers are ready). Only Safari's last
visit counts: on a freshly erased iPad, Safari's first load can send `Version/... Mobile/15E148 Safari/604.1` after
the Macintosh platform, and the loads after it `Version/... Safari/605.1.15`.

Checks:
  - every visit's header matches navigator.userAgent, and no Totus visit mentions Firefox;
  - Totus's default site is byte for byte Safari's on the same simulator, navigator.platform included;
  - Totus's desktop site on iPhone is Safari's desktop site on iPad (same system, so the same version);
  - Totus's mobile site on iPad is WebKit's iPad form of Safari's iPhone string;
  - Mac Safari, when present, matches the desktop string except for a different Safari version.
Exits 1 if a check fails or a visit is missing.
"""

import json
import re
import sys

VERSION = re.compile(r"Version/[0-9.]+")


def complete_visits(results, label):
    return [visit for visit in results.get(label, []) if visit.get("header") and visit.get("js")]


def compare(results):
    """Returns (rows, failures): rows of (check, outcome, detail) for the summary."""
    rows = []
    failures = []

    def check(name, ok, detail=""):
        rows.append((name, "pass" if ok else "FAIL", detail))
        if not ok:
            failures.append(name)

    visits = {label: complete_visits(results, label)
              for label in ("iphone-safari", "iphone-totus", "ipad-safari", "ipad-totus", "mac-safari")}
    for label, needed in (("iphone-safari", 2), ("iphone-totus", 2), ("ipad-safari", 2), ("ipad-totus", 2)):
        check(f"{label} visited", len(visits[label]) >= needed,
              f"{len(visits[label])} complete visit(s), {needed} needed")

    for label, label_visits in visits.items():
        for index, visit in enumerate(label_visits):
            check(f"{label} #{index + 1} header = navigator.userAgent", visit["header"] == visit["js"], visit["header"])
            if label.endswith("-totus"):
                check(f"{label} #{index + 1} has no Firefox token",
                      "firefox" not in visit["header"].lower() and "FxiOS" not in visit["header"])

    def same(name, totus, safari):
        check(name, totus["header"] == safari["header"] and totus["platform"] == safari["platform"],
              f"Totus `{totus['header']}` ({totus['platform']}), Safari `{safari['header']}` ({safari['platform']})")

    iphone_safari = visits["iphone-safari"][-1] if visits["iphone-safari"] else None
    ipad_safari = visits["ipad-safari"][-1] if visits["ipad-safari"] else None
    iphone_totus = visits["iphone-totus"]
    ipad_totus = visits["ipad-totus"]

    if iphone_safari and iphone_totus:
        same("iPhone: Totus = Safari", iphone_totus[0], iphone_safari)
    if ipad_safari and ipad_totus:
        same("iPad: Totus = Safari (desktop site)", ipad_totus[0], ipad_safari)
    if ipad_safari and len(iphone_totus) >= 2:
        same("iPhone desktop site: Totus = Safari's desktop site", iphone_totus[-1], ipad_safari)
    if iphone_safari and len(ipad_totus) >= 2:
        expected = iphone_safari["header"].replace("(iPhone; CPU iPhone OS ", "(iPad; CPU OS ", 1)
        mobile = ipad_totus[-1]
        check("iPad mobile site: Totus = Safari's iPad form", mobile["header"] == expected and mobile["platform"] == "iPad",
              f"Totus `{mobile['header']}` ({mobile['platform']}), expected `{expected}` (iPad)")

    if visits["mac-safari"] and len(iphone_totus) >= 2:
        mac = visits["mac-safari"][-1]["header"]
        desktop = iphone_totus[-1]["header"]
        mac_version = VERSION.search(mac)
        desktop_version = VERSION.search(desktop)
        if mac_version and desktop_version and mac_version.group() != desktop_version.group():
            check("Mac Safari = desktop site, apart from the Safari version",
                  VERSION.sub("Version/x", mac) == VERSION.sub("Version/x", desktop),
                  f"Mac `{mac}`, Totus `{desktop}`: the Mac runs {mac_version.group()}, "
                  f"the simulator {desktop_version.group()}")
        else:
            check("Mac Safari = desktop site", mac == desktop, f"Mac `{mac}`, Totus `{desktop}`")
    else:
        rows.append(("Mac Safari = desktop site", "skipped", "no visit from Safari on the Mac"))

    return rows, failures


def markdown(rows):
    lines = ["| Check | Result | Detail |", "| --- | --- | --- |"]
    for name, outcome, detail in rows:
        lines.append(f"| {name} | {outcome} | {detail.replace('|', '/')} |")
    return "\n".join(lines) + "\n"


def main(argv):
    args = argv[1:]
    summary = None
    if "--summary" in args:
        index = args.index("--summary")
        summary = args[index + 1]
        del args[index:index + 2]
    if len(args) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    with open(args[0], encoding="utf-8") as file:
        results = json.load(file)
    rows, failures = compare(results)
    report = "## User-Agent: Totus and Safari\n\n" + markdown(rows)
    print(report)
    if summary:
        with open(summary, "a", encoding="utf-8") as file:
            file.write(report)
    if failures:
        print(f"FAIL: {len(failures)} check(s) failed: " + "; ".join(failures))
        return 1
    print("OK: Totus sends Safari's User-Agent")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
