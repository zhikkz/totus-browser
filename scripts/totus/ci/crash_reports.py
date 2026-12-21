#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Prints what stopped each crashed run of a process, and the frames of the thread that crashed.

macOS writes a crash report (.ips) to ~/Library/Logs/DiagnosticReports for each crash of a simulator app, the
ClientTests' host app included. xcodebuild only says the host crashed and starts it again; the report shows where.

Usage: crash_reports.py DIR [--process Client] [--frames 40]
A report is a line of JSON (its header) followed by a JSON body. Reports of other processes are left out, and
reports that cannot be read are named.
"""

import argparse
import json
import sys
from pathlib import Path


def read_report(path):
    """`(header, body)` of an .ips crash report."""
    header, _, body = path.read_text(encoding="utf-8", errors="replace").partition("\n")
    return json.loads(header), json.loads(body)


def crashed_thread(body):
    """The thread the report marks as the one that crashed, or None."""
    threads = body.get("threads") or []
    index = body.get("faultingThread")
    if isinstance(index, int) and 0 <= index < len(threads):
        return threads[index]
    return next((thread for thread in threads if thread.get("triggered")), None)


def frame_line(frame, images):
    index = frame.get("imageIndex")
    image = images[index].get("name", "?") if isinstance(index, int) and 0 <= index < len(images) else "?"
    symbol = frame.get("symbol") or f"+0x{frame.get('imageOffset', 0):x}"
    line = f"{image}: {symbol}"
    if frame.get("sourceFile"):
        line += f" ({frame['sourceFile']}:{frame.get('sourceLine', '?')})"
    return line


def describe(header, body, frames=40):
    """Lines on one crash: when, the exception, the messages the process left, and the crashed thread's frames."""
    name = body.get("procName") or header.get("app_name", "?")
    lines = [f"{name} crashed at {header.get('timestamp') or body.get('captureTime', '?')}"]
    exception = body.get("exception") or {}
    if exception:
        lines.append(f"  {exception.get('type', '?')} {exception.get('signal', '')}".rstrip())
    for messages in (body.get("asi") or {}).values():
        lines.extend(f"  {message}" for message in messages)
    thread = crashed_thread(body)
    if thread is None:
        return lines + ["  No thread is marked as the one that crashed"]
    queue = thread.get("queue") or thread.get("name")
    lines.append(f"  Crashed thread{f' ({queue})' if queue else ''}:")
    images = body.get("usedImages") or []
    stack = thread.get("frames") or []
    lines.extend(f"    {frame_line(frame, images)}" for frame in stack[:frames])
    if len(stack) > frames:
        lines.append(f"    ... {len(stack) - frames} more frames")
    return lines


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("directory", type=Path)
    parser.add_argument("--process", default="Client")
    parser.add_argument("--frames", type=int, default=40)
    args = parser.parse_args(argv)
    found = 0
    for path in sorted(args.directory.glob("*.ips")) if args.directory.is_dir() else []:
        try:
            header, body = read_report(path)
        except (OSError, ValueError) as error:
            print(f"{path.name}: not readable ({error})")
            continue
        if args.process not in (header.get("app_name"), body.get("procName")):
            continue
        found += 1
        print(f"--- {path.name}")
        print("\n".join(describe(header, body, args.frames)))
    if not found:
        print(f"No crash reports of {args.process} in {args.directory}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
