#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Prints the lines a log got in a window of time.

Usage: log_window.py LOG START SECONDS [--lead SECONDS] [--grep REGEX] [--max N]

Each entry of the log starts with its date and time, `YYYY-MM-DD HH:MM:SS.mmm`, as the app's own log and
`log show --style compact` write them; a line without one belongs to the entry before it. START has the same form
(the fraction of a second can be left out) and the same time zone, and the window runs from START for SECONDS, or
from --lead seconds before START. With --grep only the lines matching REGEX are printed, with --max at most N of
them, and a last line says how many were left out.
"""

import argparse
import re
import sys
from datetime import datetime, timedelta

STAMP = re.compile(r"^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?)")


def parse_time(text):
    """Returns the datetime of `YYYY-MM-DD HH:MM:SS[.fraction]` at the start of `text`, or None."""
    match = STAMP.match(text.strip())
    if not match:
        return None
    clock = match.group(2)
    return datetime.strptime(f"{match.group(1)} {clock}", "%Y-%m-%d %H:%M:%S.%f" if "." in clock else
                             "%Y-%m-%d %H:%M:%S")


def window(lines, start, seconds, pattern=None):
    """Yields the lines, without their line ends, of the entries from `start` to `start` + `seconds` that match
    `pattern`. The log is in time order: the first entry after the window ends it."""
    end = start + timedelta(seconds=seconds)
    current = None
    for line in lines:
        current = parse_time(line) or current
        if current is None or current < start:
            continue
        if current > end:
            return
        if pattern is None or pattern.search(line):
            yield line.rstrip("\r\n")


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("log")
    parser.add_argument("start")
    parser.add_argument("seconds", type=float)
    parser.add_argument("--lead", type=float, default=0)
    parser.add_argument("--grep")
    parser.add_argument("--max", type=int)
    args = parser.parse_args(argv)
    start = parse_time(args.start)
    if start is None:
        print(f"log_window.py: START is not YYYY-MM-DD HH:MM:SS: {args.start}", file=sys.stderr)
        return 2
    pattern = re.compile(args.grep) if args.grep else None
    with open(args.log, encoding="utf-8", errors="replace") as file:
        lines = list(window(file, start - timedelta(seconds=args.lead), args.lead + args.seconds, pattern))
    shown = lines if args.max is None else lines[:args.max]
    for line in shown:
        print(line)
    if len(shown) < len(lines):
        print(f"... {len(lines) - len(shown)} more line(s) in the window")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
