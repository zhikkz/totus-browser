#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Reads the lists of ClientTests that Totus CI treats specially.

known-test-failures.txt   fail on the unmodified upstream base too: run, listed, never fail the job
upstream-flaky-tests.txt  fail now and then on the upstream base too: run, a failure only warns
fixed-flaky-tests.txt     were flaky because of Totus and are fixed: earlier flaky warnings stop counting

Each entry is one line of fields separated by " | ". The first two lists use
  Class/test() | upstream base commit | control runs | date checked (YYYY-MM-DD) | reason
where control runs are links to "Totus baseline tests" runs. The fixed list uses
  Class/test() | commit with the fix | reason

Usage:
  test_lists.py check [--base COMMIT]
      exit 1 if an entry is malformed or a test is in more than one list; with --base, also if a known or
      upstream-flaky entry was checked on another upstream commit, as every entry is after an upstream merge
      until a control run on the new base confirms it or it is removed
  test_lists.py names    print the known and upstream-flaky tests, space-separated, for the baseline workflow
"""

import re
import sys
from dataclasses import dataclass
from pathlib import Path

DIRECTORY = Path(__file__).resolve().parent
KNOWN = DIRECTORY / "known-test-failures.txt"
FLAKY = DIRECTORY / "upstream-flaky-tests.txt"
FIXED = DIRECTORY / "fixed-flaky-tests.txt"

TEST_ID = re.compile(r"^[A-Za-z0-9_]+/[A-Za-z0-9_]+\(\)$")
COMMIT = re.compile(r"^[0-9a-f]{40}$")
RUN = re.compile(r"https://github\.com/[\w.-]+/[\w.-]+/actions/runs/\d+")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


@dataclass(frozen=True)
class Entry:
    test: str
    commit: str
    runs: tuple
    date: str
    reason: str


def fields(text):
    for number, line in enumerate(text.splitlines(), start=1):
        line = line.strip()
        if line and not line.startswith("#"):
            yield number, [field.strip() for field in line.split(" | ")]


def parse(text):
    """Parses a known-failures or upstream-flaky list: `{test: Entry}` and a list of problems."""
    entries, problems = {}, []
    for number, parts in fields(text):
        if len(parts) != 5:
            problems.append(f"line {number}: expected 5 fields separated by ' | ', found {len(parts)}")
            continue
        test, commit, runs, date, reason = parts
        runs_found = tuple(RUN.findall(runs))
        for ok, what in ((TEST_ID.match(test), "test, Class/test()"), (COMMIT.match(commit), "full commit SHA"),
                         (runs_found, "control run link"), (DATE.match(date), "date, YYYY-MM-DD"), (reason, "reason")):
            if not ok:
                problems.append(f"line {number}: missing or malformed {what}")
        if test in entries:
            problems.append(f"line {number}: {test} is listed twice")
        entries[test] = Entry(test, commit, runs_found, date, reason)
    return entries, problems


def parse_fixed(text):
    """Parses the fixed list: `{test: commit}` and a list of problems."""
    entries, problems = {}, []
    for number, parts in fields(text):
        if len(parts) != 3 or not TEST_ID.match(parts[0]) or not COMMIT.match(parts[1]) or not parts[2]:
            problems.append(f"line {number}: expected Class/test() | full commit SHA | reason")
            continue
        entries[parts[0]] = parts[1]
    return entries, problems


def load(path=None, fixed=False):
    text = path.read_text(encoding="utf-8") if path and path.exists() else ""
    return parse_fixed(text) if fixed else parse(text)


def check(known_path=KNOWN, flaky_path=FLAKY, fixed_path=FIXED, base=None):
    known, problems = load(known_path)
    flaky, flaky_problems = load(flaky_path)
    fixed, fixed_problems = load(fixed_path, fixed=True)
    problems = [f"{known_path.name} {p}" for p in problems]
    problems += [f"{flaky_path.name} {p}" for p in flaky_problems]
    problems += [f"{fixed_path.name} {p}" for p in fixed_problems]
    for test in sorted(set(known) & set(flaky)):
        problems.append(f"{test} is in both {known_path.name} and {flaky_path.name}")
    for test in sorted(set(fixed) & (set(known) | set(flaky))):
        problems.append(f"{test} is fixed but still listed as an upstream failure")
    if base:
        for path, entries in ((known_path, known), (flaky_path, flaky)):
            for test, entry in sorted(entries.items()):
                if entry.commit != base:
                    problems.append(f"{path.name}: {test} was checked on upstream {entry.commit[:10]}, not on the "
                                    f"current base {base[:10]}: run it on the current base and update the entry, "
                                    "or remove it if it passes there reliably")
    return problems


def main(argv):
    base = None
    if len(argv) == 4 and argv[1] == "check" and argv[2] == "--base" and COMMIT.match(argv[3]):
        base = argv[3]
    elif len(argv) != 2 or argv[1] not in ("check", "names"):
        print(__doc__, file=sys.stderr)
        return 2
    if argv[1] == "check":
        problems = check(base=base)
        for problem in problems:
            print(problem)
        return 1 if problems else 0
    known, _ = load(KNOWN)
    flaky, _ = load(FLAKY)
    print(" ".join(test[:-2] for test in sorted(set(known) | set(flaky))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
