#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Keeps the upstream files listed in upstream-removed.txt deleted across upstream merges.

Files listed in upstream-regenerated.txt are data that Totus downloads again with a script (the block lists).
A merge conflict on one takes upstream's side; run the script again afterwards.

Usage:
  upstream_removed.py resolve   during a conflicted merge: `git rm` the unmerged paths upstream-removed.txt matches
                                (upstream changed a file Totus deleted), take upstream's side of those
                                upstream-regenerated.txt matches, then print the conflicts left; exit 1 if any are left
  upstream_removed.py clean     after a merge: `git rm` the tracked files the list matches (upstream added them back)
  upstream_removed.py check     exit 1 and print them if any tracked file matches the list
"""

import fnmatch
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIST = Path(__file__).resolve().parent / "upstream-removed.txt"
REGENERATED = Path(__file__).resolve().parent / "upstream-regenerated.txt"


def load_patterns(text):
    """Returns (include, exclude) glob lists; lines starting with "!" go to exclude."""
    include, exclude = [], []
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("!"):
            exclude.append(line[1:])
        else:
            include.append(line)
    return include, exclude


def matches(path, patterns):
    include, exclude = patterns
    return (any(fnmatch.fnmatchcase(path, pattern) for pattern in include)
            and not any(fnmatch.fnmatchcase(path, pattern) for pattern in exclude))


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout


def paths(output):
    return sorted({path for path in output.split("\0") if path})


def unmerged_paths():
    return paths(git("diff", "--name-only", "--diff-filter=U", "-z"))


def tracked_paths():
    return paths(git("ls-files", "-z"))


def remove(paths_to_remove):
    for start in range(0, len(paths_to_remove), 100):
        git("rm", "-q", "--", *paths_to_remove[start:start + 100])


def take_upstream(path):
    """Resolves a conflict with upstream's side, which can also be a deletion."""
    stages = {line.split()[2] for line in git("ls-files", "-u", "--", path).splitlines()}
    if "3" in stages:
        git("checkout", "--theirs", "--", path)
        git("add", "--", path)
    else:
        git("rm", "-q", "--", path)


def main(argv):
    if len(argv) != 2 or argv[1] not in ("resolve", "clean", "check"):
        print(__doc__, file=sys.stderr)
        return 2
    patterns = load_patterns(LIST.read_text(encoding="utf-8"))
    command = argv[1]

    if command == "resolve":
        regenerated_patterns = load_patterns(REGENERATED.read_text(encoding="utf-8"))
        conflicts = unmerged_paths()
        removed = [path for path in conflicts if matches(path, patterns)]
        if removed:
            remove(removed)
            print("Deleted again (upstream changed files Totus removed):")
            print("\n".join(f"  {path}" for path in removed))
        regenerated = [path for path in conflicts if path not in removed and matches(path, regenerated_patterns)]
        for path in regenerated:
            take_upstream(path)
        if regenerated:
            print("Took upstream's version (run scripts/totus/update_block_lists.py again before the next release):")
            print("\n".join(f"  {path}" for path in regenerated))
        left = [path for path in conflicts if path not in removed and path not in regenerated]
        if left:
            print("Conflicts left to resolve by hand:")
            print("\n".join(f"  {path}" for path in left))
            return 1
        return 0

    listed = [path for path in tracked_paths() if matches(path, patterns)]
    if command == "clean":
        if listed:
            remove(listed)
            print("Deleted again (upstream added files Totus removed):")
            print("\n".join(f"  {path}" for path in listed))
        return 0

    if listed:
        print("Tracked files that upstream-removed.txt lists as removed:")
        print("\n".join(f"  {path}" for path in listed))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
