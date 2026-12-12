# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Makes the tests' leak check say what still references an object it finds alive, for the baseline workflow.

`patch` rewrites `trackForMemoryLeaks` in TestKit: when the object outlives the test, the check logs the test
process, the object's address and the test, then holds the main thread while the workflow asks `leaks` what
references the object. After the assertion it lets the main thread run, and logs whether and when the object goes.
`parse` reads the logged line back for the workflow.
"""

import argparse
import re
import sys
from pathlib import Path

ORIGINAL = """    @MainActor
    func trackForMemoryLeaks(_ object: AnyObject?, file: StaticString = #filePath, line: UInt = #line) {
        addTeardownBlock { [weak object] in
            XCTAssertNil(object, "Memory leak detected in \\(file):\\(line)", file: file, line: line)
        }
    }
"""

PATCHED = """    @MainActor
    func trackForMemoryLeaks(_ object: AnyObject?, file: StaticString = #filePath, line: UInt = #line) {
        // TOTUS-LEAK-TRACE: added by the baseline workflow, never committed.
        let testName = name
        addTeardownBlock { [weak object] in
            if let address = object.map({ UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) }) {
                let pid = ProcessInfo.processInfo.processIdentifier
                NSLog("%@", "TotusLeakTrace: pid=\\(pid) address=0x\\(String(address, radix: 16)) test=\\(testName)")
                Thread.sleep(forTimeInterval: __HOLD__)
                NSLog("%@", "TotusLeakTrace: after the main thread waited __HOLD__ s, the object is "
                      + (object == nil ? "released" : "still alive"))
            }
            XCTAssertNil(object, "Memory leak detected in \\(file):\\(line)", file: file, line: line)
            if object != nil {
                let start = Date()
                while object != nil, Date().timeIntervalSince(start) < 30 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
                let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                NSLog("%@", "TotusLeakTrace: with the main thread running, the object is "
                      + (object == nil ? "released after \\(elapsed) ms" : "still alive after 30 s"))
            }
        }
    }
"""

LINE = re.compile(r"TotusLeakTrace: pid=(\d+) address=(0x[0-9a-f]+) test=(.*?)\s*$")


def patch(source, hold_seconds):
    """The source with the tracing leak check, or None when it has no leak check this script knows."""
    if source.count(ORIGINAL) != 1:
        return None
    return source.replace(ORIGINAL, PATCHED.replace("__HOLD__", str(hold_seconds)))


def parse(line):
    """(pid, address, test) of a logged leak, or None."""
    match = LINE.search(line)
    return match.groups() if match else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    patch_command = commands.add_parser("patch", help="add the trace to TestKit's leak check")
    patch_command.add_argument("file", type=Path)
    patch_command.add_argument("--hold", type=int, default=120, help="seconds the main thread waits")
    parse_command = commands.add_parser("parse", help="print the pid, address and test of a logged leak")
    parse_command.add_argument("line")
    args = parser.parse_args(argv)

    if args.command == "patch":
        patched = patch(args.file.read_text(), args.hold)
        if patched is None:
            print(f"{args.file} has no leak check this script knows", file=sys.stderr)
            return 1
        args.file.write_text(patched)
        print(f"Added the leak trace to {args.file}")
        return 0
    parsed = parse(args.line)
    if parsed is None:
        return 1
    print(" ".join(parsed))
    return 0


if __name__ == "__main__":
    sys.exit(main())
