#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Shows what held up the main thread around the ClientTests that failed or passed only when run again.

The ClientTests bundle (firefox-ios-tests/Tests/ClientTests/Totus/TotusTestTimeline.swift) prints a line when each
test starts and ends, one for each time the main thread took half a second or more to answer, and one (a task stall)
for each time a detached Swift task took that long to start. For each test in the given files, this prints the
failures xcodebuild reported for it, and every stall that began from WINDOW seconds before one of its runs to that
run's end, with the test that was running when the stall began. Then it prints the longest stalls of the whole run,
the longest test runs and gaps between them, and the test that was running at each crash of the test process.
Under each run of those tests and each of the longest runs, it gives how long each step the test marked took
(`TotusTestTimeline.step`), from the step before it or from the start of the run.
With --classes, it also prints how long the tests of each named class took and how much of that the main thread
spent stalled, to compare runs of different commits, and before that the class's results as xcodebuild printed
them, which logs without a timeline (upstream's) have too.
With --long-run SECONDS, it prints only `EPOCH START END SECONDS TEST` for the longest test run of SECONDS or more,
or nothing if no run took that long: START and END are in UTC, as `YYYY-MM-DDTHH:MM:SS.mmm`, which log_window.py
reads.
The tests run one at a time, so a run whose end is missing from the log (the line was cut off) is taken to have
ended when the next one started.

Usage: timeline.py LOG [TESTS ...] [--window 5] [--longest 15] [--classes CLASS ...] [--long-run SECONDS]
TESTS files hold one `Class/test` or `Class/test()` per line, optionally followed by a tab and a note
(rerun.txt and flagged.txt from test_summary.py).
"""

import argparse
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

PREFIX = "TotusTimeline:"
LINE = re.compile(re.escape(PREFIX) + r" (\d+(?:\.\d+)?) (start|end|stall) ?(.*)$")
TASK_STALL = re.compile(re.escape(PREFIX) + r" (\d+(?:\.\d+)?) taskstall (\d+)ms")
STEP = re.compile(re.escape(PREFIX) + r" (\d+(?:\.\d+)?) step (.*)$")
TEST_NAME = re.compile(r"-\[(?:\w+\.)?(\w+) (\w+)")
STALL = re.compile(r"(\d+)ms")
FATAL = re.compile(r"(Fatal error: .*)$")
SUITE = re.compile(r"Test Suite '(\w+)' (passed|failed) at")
EXECUTED = re.compile(r"Executed (\d+) tests?, with (\d+) failures? \(\d+ unexpected\) in (\d+(?:\.\d+)?) ")
FAILURE = re.compile(r"(\w+\.swift:\d+): error: -\[(?:\w+\.)?(\w+) (\w+)\] : (.*)$")
MAX_FAILURES = 5


def test_id(name):
    """`Class/test` for an XCTestCase name such as `-[ClientTests.Class test]`, or what is left of a cut-off one."""
    match = TEST_NAME.search(name)
    return f"{match.group(1)}/{match.group(2)}" if match else name.strip()


def read_events(log):
    """`(runs, stalls)`: runs are `(test, start, end)` in order (end is None if the run never ended), stalls are
    `(start, milliseconds)`."""
    runs, stalls, open_runs = [], [], {}
    for line in log.splitlines():
        match = LINE.search(line)
        if not match:
            continue
        time, kind, rest = float(match.group(1)), match.group(2), match.group(3)
        if kind == "stall":
            duration = STALL.search(rest)
            if duration:
                stalls.append((time, int(duration.group(1))))
        elif kind == "start":
            test = test_id(rest)
            open_runs[test] = len(runs)
            runs.append((test, time, None))
        else:
            index = open_runs.pop(test_id(rest), None)
            if index is not None:
                test, start, _ = runs[index]
                runs[index] = (test, start, time)
    return runs, sorted(stalls)


def read_task_stalls(log):
    """`(start, milliseconds)` of each task stall, in order."""
    return sorted((float(match.group(1)), int(match.group(2))) for match in map(TASK_STALL.search, log.splitlines())
                  if match)


def read_steps(log):
    """`(time, name)` of each step a test marked, in order."""
    return sorted((float(match.group(1)), match.group(2).strip()) for match in map(STEP.search, log.splitlines())
                  if match)


def step_lines(steps, start, end):
    """A line for each step from `start` to `end`: how long it took from the step before it, or from `start`."""
    lines, previous = [], start
    for time, name in steps:
        if start <= time <= end:
            lines.append(f"    step after {time - previous:.1f} s: {name}")
            previous = time
    return lines


def running_at(runs, time):
    """The test running at `time`, or `after <test>` between tests."""
    previous = None
    for index, (test, start, end) in enumerate(runs):
        if start > time:
            break
        if end is None:
            end = runs[index + 1][1] if index + 1 < len(runs) else float("inf")
        if time <= end:
            return test
        previous = test
    return f"after {previous}" if previous else "before the first test"


def crashes(log):
    """`(test, message)` for each fatal error in the log, with the test that had started and not ended before it."""
    found, running = [], None
    for line in log.splitlines():
        match = LINE.search(line)
        if match and match.group(2) == "start":
            running = test_id(match.group(3))
        elif match and match.group(2) == "end":
            running = None
        else:
            fatal = FATAL.search(line)
            if fatal and (not found or found[-1] != (running, fatal.group(1))):
                found.append((running, fatal.group(1)))
    return found


def failures(log, test):
    """Each different failure xcodebuild reported for `test`, after the file and line it was reported at."""
    found = []
    for match in map(FAILURE.search, log.splitlines()):
        if match and f"{match.group(2)}/{match.group(3)}" == test:
            failure = f"{match.group(1)}: {match.group(4)}"
            if failure not in found:
                found.append(failure)
    return found


def longest_spans(runs, count):
    """The `count` longest test runs and gaps between runs, as `(seconds, what, start)`."""
    spans = []
    for index, (test, start, end) in enumerate(runs):
        following = runs[index + 1] if index + 1 < len(runs) else None
        if end is None:
            end = following[1] if following else start
        spans.append((end - start, test, start))
        if following and following[1] > end:
            spans.append((following[1] - end, f"between {test} and {following[0]}", end))
    return sorted(spans, key=lambda span: -span[0])[:count]


def long_run(runs, seconds):
    """`EPOCH START END SECONDS TEST` for the longest test run of `seconds` or more, or None."""
    longest = None
    for index, (test, start, end) in enumerate(runs):
        if end is None:
            end = runs[index + 1][1] if index + 1 < len(runs) else start
        if end - start >= seconds and (longest is None or end - start > longest[2] - longest[1]):
            longest = (test, start, end)
    if longest is None:
        return None
    test, start, end = longest
    return f"{start:.3f} {utc_stamp(start)} {utc_stamp(end)} {end - start:.1f} {test}"


def read_tests(paths):
    tests = []
    for path in paths:
        if not path.exists():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            test = line.split("\t", 1)[0].strip().removesuffix("()")
            if test and test not in tests:
                tests.append(test)
    return tests


def clock(time):
    return datetime.fromtimestamp(time, tz=timezone.utc).strftime("%H:%M:%S.%f")[:-3]


def utc_stamp(time):
    return datetime.fromtimestamp(time, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3]


def class_summary(runs, stalls, name, task_stalls=()):
    """One line on the runs of the tests of class `name`: their count and length, and the stalls (and task stalls, when
    `task_stalls` has any) that began in them."""
    spans = []
    for index, (test, start, end) in enumerate(runs):
        if test.split("/", 1)[0] != name:
            continue
        if end is None:
            end = runs[index + 1][1] if index + 1 < len(runs) else start
        spans.append((start, end))
    if not spans:
        return f"{name}: never started"
    inside = [ms for time, ms in stalls if any(start <= time <= end for start, end in spans)]
    length = sum(end - start for start, end in spans)
    line = (f"{name}: {len(spans)} runs in {length:.1f} s, {len(inside)} stalls of {sum(inside) / 1000:.1f} s, "
            f"longest {max(inside, default=0)} ms")
    if task_stalls:
        tasks = [ms for time, ms in task_stalls if any(start <= time <= end for start, end in spans)]
        line += f"; {len(tasks)} task stalls of {sum(tasks) / 1000:.1f} s, longest {max(tasks, default=0)} ms"
    return line


def suite_results(log, name):
    """One line for each time xcodebuild reported the end of class `name`'s tests: whether they passed, how many
    ran and failed, and how long they took."""
    lines, ended = [], None
    for line in log.splitlines():
        if ended:
            executed = EXECUTED.search(line)
            if executed:
                tests, failures, seconds = executed.groups()
                lines.append(f"{name}: {ended}, {tests} tests, {failures} failures, {float(seconds):.1f} s (xcodebuild)")
            ended = None
        suite = SUITE.search(line)
        if suite and suite.group(1) == name:
            ended = suite.group(2)
    return lines or [f"{name}: no result from xcodebuild"]


def report(log, tests, window=5.0, longest=15, classes=()):
    lines = [line for name in classes for line in suite_results(log, name)]
    runs, stalls = read_events(log)
    task_stalls = read_task_stalls(log)
    steps = read_steps(log)
    if not runs:
        return lines + ["No timeline in the log."]
    for test in tests:
        attempts = [(start, end, runs[index + 1][1] if index + 1 < len(runs) else float("inf"))
                    for index, (name, start, end) in enumerate(runs) if name == test]
        lines.append(test)
        lines.extend(f"  failed: {failure}" for failure in failures(log, test)[:MAX_FAILURES])
        if not attempts:
            lines.append("  never started")
        for number, (start, end, following) in enumerate(attempts, 1):
            last = end if end is not None else float("inf")
            length = f"{end - start:.2f} s" if end is not None else "did not end"
            lines.append(f"  run {number}: {clock(start)}, {length}")
            lines.extend(step_lines(steps, start, end if end is not None else following))
            near = sorted([(time, ms, "stall") for time, ms in stalls if start - window <= time <= last]
                          + [(time, ms, "task stall") for time, ms in task_stalls if start - window <= time <= last])
            for time, ms, kind in near:
                lines.append(f"    {kind} {ms} ms at {clock(time)}, in {running_at(runs, time)}")
            if not near:
                lines.append("    no stall")
    lines.extend(class_summary(runs, stalls, name, task_stalls) for name in classes)
    total = sum(ms for _, ms in stalls) / 1000
    lines.append(f"Longest main-thread stalls ({len(stalls)} in all, {total:.1f} s in total):")
    for time, ms in sorted(stalls, key=lambda stall: -stall[1])[:longest]:
        lines.append(f"  {ms} ms at {clock(time)}, in {running_at(runs, time)}")
    if task_stalls:
        total = sum(ms for _, ms in task_stalls) / 1000
        lines.append(f"Longest task stalls ({len(task_stalls)} in all, {total:.1f} s in total):")
        for time, ms in sorted(task_stalls, key=lambda stall: -stall[1])[:longest]:
            lines.append(f"  {ms} ms at {clock(time)}, in {running_at(runs, time)}")
    if longest:
        lines.append(f"Longest test runs and gaps between them ({len(runs)} runs):")
        names = {test for test, _, _ in runs}
        for seconds, what, start in longest_spans(runs, longest):
            lines.append(f"  {seconds:.1f} s from {clock(start)}, {what}")
            if what in names:
                lines.extend(step_lines(steps, start, start + seconds))
    for test, message in crashes(log):
        lines.append(f"Crash in {test or 'no running test'}: {message}")
    return lines


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("log", type=Path)
    parser.add_argument("tests", type=Path, nargs="*")
    parser.add_argument("--window", type=float, default=5.0)
    parser.add_argument("--longest", type=int, default=15)
    parser.add_argument("--classes", nargs="*", default=[])
    parser.add_argument("--long-run", type=float)
    args = parser.parse_args(argv)
    log = args.log.read_text(encoding="utf-8", errors="replace") if args.log.exists() else ""
    if args.long_run is not None:
        found = long_run(read_events(log)[0], args.long_run)
        if found:
            print(found)
        return 0
    print("\n".join(report(log, read_tests(args.tests), args.window, args.longest, args.classes)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
