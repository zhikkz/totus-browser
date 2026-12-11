# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Runs SwiftLint on the Swift files Totus adds or changes and fails on the violations Totus causes.

The Xcode build phase lints only files that differ from HEAD, so a clean CI checkout lints nothing.
A violation counts when it is in a file Totus adds, on a line Totus adds, or, anywhere else in a
changed file, when linting the upstream copy of that file does not report it.
"""

import argparse
import collections
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SEVERITY = {"warning": 1, "error": 2}
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")


def git(*args, cwd=ROOT):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout


def changed_files(name_status):
    """Maps each added, modified or renamed Swift file to its upstream path, or None when Totus adds it."""
    files = {}
    for line in name_status.splitlines():
        fields = line.split("\t")
        status = fields[0][:1]
        if status == "A" and fields[1].endswith(".swift"):
            files[fields[1]] = None
        elif status == "M" and fields[1].endswith(".swift"):
            files[fields[1]] = fields[1]
        elif status in "RC" and fields[2].endswith(".swift"):
            files[fields[2]] = fields[1] if fields[1].endswith(".swift") else None
    return files


def added_lines(diff):
    """Reads `git diff -U0` output into the line numbers each file gains."""
    lines, current = {}, None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            current = line[6:] if line.startswith("+++ b/") else None
            if current is not None:
                lines.setdefault(current, set())
        elif current is not None and (match := HUNK.match(line)):
            start, count = int(match.group(1)), int(match.group(2) or 1)
            lines[current].update(range(start, start + count))
    return lines


def relative(path, root):
    try:
        return Path(path).resolve().relative_to(Path(root).resolve()).as_posix()
    except ValueError:
        return Path(path).as_posix()


def key(violation, text):
    return violation["rule_id"], text.strip()


def select(violations, root, files, added, upstream_violations, read_line):
    """Keeps the violations Totus causes.

    files: changed_files(); added: added_lines(); upstream_violations: SwiftLint's reports on the upstream
    copies, as (rule, line text) -> severities; read_line(path, number) returns a line of the current file.
    """
    remaining = {name: sorted(levels) for name, levels in upstream_violations.items()}
    kept = []
    for violation in sorted(violations, key=lambda item: (item["file"], item["line"] or 0)):
        path = relative(violation["file"], root)
        if path not in files:
            continue
        line = violation["line"] or 1
        if files[path] is None or line in added.get(path, set()):
            kept.append((path, violation))
            continue
        levels = remaining.get(key(violation, read_line(path, line)), [])
        severity = SEVERITY.get(violation["severity"].lower(), 2)
        match = next((level for level in levels if level >= severity), None)
        if match is None:
            kept.append((path, violation))
        else:
            levels.remove(match)
    return kept


def annotation(path, violation):
    level = "error" if violation["severity"].lower() == "error" else "warning"
    reason = violation["reason"].replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    return f"::{level} file={path},line={violation['line'] or 1}::{violation['rule_id']}: {reason}"


def lint(swiftlint, paths, cwd):
    if not paths:
        return []
    result = subprocess.run(
        [swiftlint, "lint", "--quiet", "--force-exclude", "--reporter", "json", *paths],
        cwd=cwd, capture_output=True, text=True,
    )
    if result.returncode not in (0, 2):
        sys.stderr.write(result.stderr)
        raise SystemExit(f"SwiftLint exited with {result.returncode}")
    return json.loads(result.stdout or "[]")


def upstream_reports(swiftlint, base, files, root):
    """Lints the upstream copy of each changed file, with today's configurations at the same paths."""
    with tempfile.TemporaryDirectory() as temporary:
        copy = Path(temporary)
        for config in git("ls-files", "*.swiftlint.yml", ".swiftlint.yml", cwd=root).split():
            (copy / config).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(Path(root) / config, copy / config)
        paths = []
        for path, upstream in files.items():
            if upstream is None:
                continue
            (copy / path).parent.mkdir(parents=True, exist_ok=True)
            (copy / path).write_text(git("show", f"{base}:{upstream}", cwd=root))
            paths.append(path)
        reports = collections.defaultdict(list)
        lines = {}
        for violation in lint(swiftlint, paths, copy):
            path = relative(violation["file"], copy)
            if path not in lines:
                lines[path] = (copy / path).read_text().splitlines()
            number = violation["line"] or 1
            text = lines[path][number - 1] if number <= len(lines[path]) else ""
            reports[key(violation, text)].append(SEVERITY.get(violation["severity"].lower(), 2))
        return reports


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, help="the upstream commit Totus started from")
    parser.add_argument("--swiftlint", default="swiftlint")
    args = parser.parse_args(argv)

    files = changed_files(git("diff", "--name-status", "-M", "--diff-filter=AMRC", args.base))
    added = added_lines(git("diff", "-U0", "-M", args.base, "--", "*.swift"))
    present = {path: upstream for path, upstream in files.items() if (ROOT / path).exists()}
    violations = lint(args.swiftlint, sorted(present), ROOT)
    upstream = upstream_reports(args.swiftlint, args.base, present, ROOT)
    cache = {}

    def read_line(path, number):
        if path not in cache:
            cache[path] = (ROOT / path).read_text().splitlines()
        return cache[path][number - 1] if number <= len(cache[path]) else ""

    kept = select(violations, ROOT, present, added, upstream, read_line)
    for path, violation in kept:
        print(annotation(path, violation))
    print(f"Linted {len(present)} Swift files Totus adds or changes: {len(kept)} violations Totus causes.")
    return 1 if kept else 0


if __name__ == "__main__":
    sys.exit(main())
