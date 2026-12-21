#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Compares the User-Agents Totus and Safari sent to ua_echo_server.py.

Usage: ua_compare.py RESULTS.json [--summary FILE] [--devices iphone,ipad]

--devices names the simulators the test ran on (both by default); the others are not checked.

Expected visits, each with the request header and what the page's script saw:
  iphone-safari  Safari on the iPhone simulator: the default (mobile) site at least twice, then the desktop site
                 ("Request Desktop Website")
  iphone-totus   Totus on the iPhone simulator: the default (mobile) site first, the desktop site last
  ipad-safari    Safari on the iPad simulator: the default (desktop) site at least twice, then the mobile site
                 ("Request Mobile Website")
  ipad-totus     Totus on the iPad simulator: the default (desktop) site first, the mobile site last
A visit is a desktop one when its User-Agent names the Macintosh. Totus's visits in between are reloads (the app
reloads tabs once its content blockers are ready). Only Safari's last visit of each form counts: on a freshly
erased iPad, Safari's first load can send `Version/... Mobile/15E148 Safari/604.1` after the Macintosh platform,
and the loads after it `Version/... Safari/605.1.15`.

Totus also fetches the page outside its web views (to find the site's icon); those requests have no script report
and are left out of the visits above.

When xcodebuild ran the test on a device more than once, only the visits of its last run count: the server marks
where each run starts (`_attempts` in RESULTS.json).

Checks, on each simulator:
  - every visit's header matches navigator.userAgent, and no Totus visit mentions Firefox;
  - each Totus request without a script report sends a User-Agent Safari sent on the same simulator;
  - Totus's default site is byte for byte Safari's default site, navigator.platform included;
  - Totus's other site (desktop on iPhone, mobile on iPad) is byte for byte what Safari sends when asked for it,
    Safari version and navigator.platform included.
Exits 1 if a check fails or a visit is missing.
"""

import json
import sys

DEVICES = {
    "iphone": ("iPhone", "mobile", "desktop"),
    "ipad": ("iPad", "desktop", "mobile"),
}

ATTEMPTS = "_attempts"


def last_runs(results):
    """Returns (visits, runs): each label's visits from the last run of the test on its device, and how many times
    the test ran on each device that marked its runs."""
    attempts = results.get(ATTEMPTS, {})
    visits = {}
    for label, entries in results.items():
        if label == ATTEMPTS:
            continue
        device = label.split("-", 1)[0]
        start = attempts.get(device, {}).get("starts", {}).get(label, 0)
        visits[label] = entries[start:]
    runs = {device: marks.get("runs", 1) for device, marks in attempts.items()}
    return visits, runs


def complete_visits(results, label):
    return [visit for visit in results.get(label, []) if visit.get("header") and visit.get("js")]


def site_form(visit):
    return "desktop" if "(Macintosh;" in visit["header"] else "mobile"


def compare(results, devices=tuple(DEVICES)):
    """Returns (rows, failures): rows of (check, outcome, detail) for the summary, for the simulators in `devices`."""
    results, runs = last_runs(results)
    rows = [(f"{device} test runs", "note", f"{count} runs; the visits of the last are checked")
            for device, count in sorted(runs.items()) if count > 1]
    failures = []

    def check(name, ok, detail=""):
        rows.append((name, "pass" if ok else "FAIL", detail))
        if not ok:
            failures.append(name)

    def same(name, totus, safari):
        check(name, totus["header"] == safari["header"] and totus["platform"] == safari["platform"],
              f"Totus `{totus['header']}` ({totus['platform']}), Safari `{safari['header']}` ({safari['platform']})")

    for device, (name, default, other) in DEVICES.items():
        if device not in devices:
            continue
        safari = complete_visits(results, f"{device}-safari")
        totus = complete_visits(results, f"{device}-totus")
        safari_default = [visit for visit in safari if site_form(visit) == default]
        safari_other = [visit for visit in safari if site_form(visit) == other]
        check(f"{device}-safari visited", len(safari_default) >= 2 and len(safari_other) >= 1,
              f"{len(safari_default)} {default} and {len(safari_other)} {other} visit(s), 2 and 1 needed")
        check(f"{device}-totus visited", len(totus) >= 2, f"{len(totus)} complete visit(s), 2 needed")

        for label, label_visits in ((f"{device}-safari", safari), (f"{device}-totus", totus)):
            for index, visit in enumerate(label_visits):
                check(f"{label} #{index + 1} header = navigator.userAgent", visit["header"] == visit["js"],
                      visit["header"])
                if label.endswith("-totus"):
                    check(f"{label} #{index + 1} has no Firefox token",
                          "firefox" not in visit["header"].lower() and "FxiOS" not in visit["header"])

        safari_headers = {visit["header"] for visit in safari}
        app_requests = [visit for visit in results.get(f"{device}-totus", []) if not visit.get("js")]
        for index, visit in enumerate(app_requests):
            check(f"{device}-totus request #{index + 1} without a page report sends one of Safari's User-Agents",
                  visit.get("header") in safari_headers, visit.get("header", ""))

        if safari_default and totus:
            same(f"{name}: Totus = Safari", totus[0], safari_default[-1])
        if safari_other and len(totus) >= 2:
            same(f"{name} {other} site: Totus = Safari's {other} site", totus[-1], safari_other[-1])

    return rows, failures


def markdown(rows):
    lines = ["| Check | Result | Detail |", "| --- | --- | --- |"]
    for name, outcome, detail in rows:
        lines.append(f"| {name} | {outcome} | {detail.replace('|', '/')} |")
    return "\n".join(lines) + "\n"


def option(args, name):
    """Removes `name VALUE` from `args` and returns VALUE, or None when it is not there."""
    if name not in args:
        return None
    index = args.index(name)
    value = args[index + 1] if index + 1 < len(args) else None
    del args[index:index + 2]
    return value


def main(argv):
    args = argv[1:]
    summary = option(args, "--summary")
    devices = option(args, "--devices")
    devices = tuple(devices.replace(",", " ").split()) if devices is not None else tuple(DEVICES)
    if len(args) != 1 or not devices or set(devices) - set(DEVICES):
        print(__doc__, file=sys.stderr)
        return 2
    with open(args[0], encoding="utf-8") as file:
        results = json.load(file)
    rows, failures = compare(results, devices)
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
