# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Makes the tests' leak check say what still references an object it finds alive, for the baseline workflow.

`patch` rewrites `trackForMemoryLeaks` in TestKit: when the object outlives the test, the check logs the test
process, the object's address and the test, then holds the main thread while the workflow asks `leaks` what
references the object. After the assertion it logs the web view's pending visible-rect update and the last calls
that scheduled one, with their stacks, commits the main thread's Core Animation transaction, then lets the main
thread run, and logs whether and when the object goes.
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
        TotusLeakTrace.install()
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
            if let alive = object {
                TotusLeakTrace.describe(alive).forEach { NSLog("%@", "TotusLeakTrace: \\($0)") }
            }
            if object != nil {
                CATransaction.flush()
                NSLog("%@", "TotusLeakTrace: after CATransaction.flush() on the main thread, the object is "
                      + (object == nil ? "released" : "still alive"))
            }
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

HELPER = """
// TOTUS-LEAK-TRACE: added by the baseline workflow, never committed.
/// Records, on each web view, the last calls that scheduled a visible-rect update, whose pending
/// Core Animation pre-commit handler keeps the web view alive.
enum TotusLeakTrace {
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static let eventsKey = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
    nonisolated(unsafe) private static let firstUpdateKey = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)

    @MainActor
    static func install() {
        guard !installed else { return }
        installed = true
        NSLog("%@", "TotusLeakTrace: at the first leak check, \\(webKitProcesses())")
        hook("_addUpdateVisibleContentRectPreCommitHandler")
        hookWithArgument("_scheduleVisibleContentRectUpdateAfterScrollInView:")
    }

    /// The web content processes of WebKit's shared process pool, from its test-only accessors.
    private static func webKitProcesses() -> String {
        let shared = NSSelectorFromString("_sharedProcessPool")
        guard let poolClass = NSClassFromString("WKProcessPool"),
              let sharedMethod = class_getClassMethod(poolClass, shared) else {
            return "WebKit has no shared process pool"
        }
        typealias Shared = @convention(c) (AnyObject, Selector) -> AnyObject?
        let sharedPool = unsafeBitCast(method_getImplementation(sharedMethod), to: Shared.self)
        guard let pool = sharedPool(poolClass as AnyObject, shared) as? NSObject else {
            return "WebKit has no shared process pool"
        }
        func count(_ name: String) -> String {
            let selector = NSSelectorFromString(name)
            guard pool.responds(to: selector), let implementation = pool.method(for: selector) else { return "?" }
            typealias Count = @convention(c) (AnyObject, Selector) -> Int
            return String(unsafeBitCast(implementation, to: Count.self)(pool, selector))
        }
        var prewarmed = "?"
        let prewarmedSelector = NSSelectorFromString("_hasPrewarmedWebProcess")
        if pool.responds(to: prewarmedSelector), let implementation = pool.method(for: prewarmedSelector) {
            typealias Flag = @convention(c) (AnyObject, Selector) -> Bool
            prewarmed = unsafeBitCast(implementation, to: Flag.self)(pool, prewarmedSelector) ? "yes" : "no"
        }
        return "web content processes \\(count("_webProcessCount")), "
            + "without prewarmed \\(count("_webProcessCountIgnoringPrewarmed")), "
            + "without prewarmed and cached \\(count("_webProcessCountIgnoringPrewarmedAndCached")); "
            + "prewarmed \\(prewarmed)"
    }

    static func describe(_ object: AnyObject) -> [String] {
        var lines = ["retain count \\(CFGetRetainCount(object))"]
        if let webViewClass = NSClassFromString("WKWebView"),
           (object as? NSObject)?.isKind(of: webViewClass) == true,
           let ivar = class_getInstanceVariable(webViewClass, "_hasScheduledVisibleRectUpdate") {
            let pointer = Unmanaged.passUnretained(object).toOpaque().advanced(by: ivar_getOffset(ivar))
            lines.append("_hasScheduledVisibleRectUpdate \\(pointer.load(as: UInt8.self))")
        }
        let events = (objc_getAssociatedObject(object, eventsKey) as? NSArray) ?? []
        lines.append("last visible-rect scheduling calls, oldest first: \\(events.count)")
        for case let event as String in events {
            lines += event.split(separator: "\\n").map(String.init)
        }
        return lines
    }

    private static func method(_ name: String) -> Method? {
        guard let webViewClass = NSClassFromString("WKWebView"),
              let method = class_getInstanceMethod(webViewClass, NSSelectorFromString(name)) else {
            NSLog("%@", "TotusLeakTrace: WKWebView has no \\(name)")
            return nil
        }
        return method
    }

    private static func hook(_ name: String) {
        guard let method = method(name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let selector = NSSelectorFromString(name)
        let replacement: @convention(block) (AnyObject) -> Void = { webView in
            record(webView, name)
            original(webView, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    private static func hookWithArgument(_ name: String) {
        guard let method = method(name) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let selector = NSSelectorFromString(name)
        let replacement: @convention(block) (AnyObject, AnyObject?) -> Void = { webView, argument in
            recordFirstCommit(webView)
            record(webView, name)
            original(webView, selector, argument)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    /// Logs, once per web view, how long after its first visible-rect update its web process's first layer tree
    /// arrived and scheduled another.
    private static func recordFirstCommit(_ webView: AnyObject) {
        let now = Date().timeIntervalSince1970
        guard let first = objc_getAssociatedObject(webView, firstUpdateKey) as? NSNumber else {
            // A web view whose first update came from its layer tree, as before the hooks, is not timed.
            let start = isCalledFromLayerTreeCommit() ? 0 : now
            objc_setAssociatedObject(webView, firstUpdateKey, NSNumber(value: start), .OBJC_ASSOCIATION_RETAIN)
            if start > 0 {
                NSLog("%@", "TotusLeakTrace: new web view; \\(webKitProcesses())")
            }
            return
        }
        guard first.doubleValue > 0, isCalledFromLayerTreeCommit() else { return }
        objc_setAssociatedObject(webView, firstUpdateKey, NSNumber(value: 0), .OBJC_ASSOCIATION_RETAIN)
        NSLog("%@", "TotusLeakTrace: first layer tree after \\(Int((now - first.doubleValue) * 1000)) ms")
    }

    private static func isCalledFromLayerTreeCommit() -> Bool {
        var info = Dl_info()
        for address in Thread.callStackReturnAddresses.prefix(20) {
            guard dladdr(UnsafeRawPointer(bitPattern: address.uintValue), &info) != 0,
                  let symbol = info.dli_sname else { continue }
            if String(cString: symbol).contains("didCommitLayerTree") {
                return true
            }
        }
        return false
    }

    private static func record(_ webView: AnyObject, _ name: String) {
        let events: NSMutableArray
        if let existing = objc_getAssociatedObject(webView, eventsKey) as? NSMutableArray {
            events = existing
        } else {
            events = NSMutableArray()
            objc_setAssociatedObject(webView, eventsKey, events, .OBJC_ASSOCIATION_RETAIN)
        }
        let thread = Thread.isMainThread ? "main thread" : "thread \\(pthread_mach_thread_np(pthread_self()))"
        let time = String(format: "%.3f", Date().timeIntervalSince1970)
        let stack = Thread.callStackSymbols.dropFirst(1).prefix(28).map { "    " + $0 }
        events.add((["\\(time) \\(name) on the \\(thread)"] + stack).joined(separator: "\\n"))
        if events.count > 8 {
            events.removeObject(at: 0)
        }
    }
}
"""

IMPORT = "import XCTest\n"

LINE = re.compile(r"TotusLeakTrace: pid=(\d+) address=(0x[0-9a-f]+) test=(.*?)\s*$")
FIRST_COMMIT = re.compile(r"TotusLeakTrace: first layer tree after (\d+) ms")
NEW_WEB_VIEW = re.compile(r"TotusLeakTrace: new web view; .*prewarmed (yes|no|\?)\s*$")


def patch(source, hold_seconds):
    """The source with the tracing leak check, or None when it has no leak check this script knows."""
    if source.count(ORIGINAL) != 1 or source.count(IMPORT) != 1:
        return None
    patched = source.replace(ORIGINAL, PATCHED.replace("__HOLD__", str(hold_seconds)))
    return patched.replace(IMPORT, "import QuartzCore\n" + IMPORT) + HELPER


def parse(line):
    """(pid, address, test) of a logged leak, or None."""
    match = LINE.search(line)
    return match.groups() if match else None


def first_commit_summary(lines, window=(900, 1100)):
    """A line on the delays logged between a web view's first visible-rect update and its first layer tree."""
    delays = sorted(int(m.group(1)) for m in map(FIRST_COMMIT.search, lines) if m)
    if not delays:
        return "No first layer tree delays logged"

    def percentile(fraction):
        return delays[min(len(delays) - 1, int(fraction * len(delays)))]

    near = sum(window[0] <= delay <= window[1] for delay in delays)
    return (f"First layer tree of {len(delays)} web views: median {percentile(0.5)} ms, 90th percentile "
            f"{percentile(0.9)} ms, longest {delays[-1]} ms; {near} between {window[0]} and {window[1]} ms")


def new_web_view_summary(lines):
    """A line on how many web views were created and how many of them found a prewarmed web process."""
    states = [m.group(1) for m in map(NEW_WEB_VIEW.search, lines) if m]
    if not states:
        return "No new web views logged"
    counts = {state: states.count(state) for state in sorted(set(states))}
    prewarmed = ", ".join(f"{state} {count}" for state, count in counts.items())
    return f"{len(states)} new web views; a prewarmed web process when created: {prewarmed}"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    patch_command = commands.add_parser("patch", help="add the trace to TestKit's leak check")
    patch_command.add_argument("file", type=Path)
    patch_command.add_argument("--hold", type=int, default=120, help="seconds the main thread waits")
    parse_command = commands.add_parser("parse", help="print the pid, address and test of a logged leak")
    parse_command.add_argument("line")
    summary_command = commands.add_parser("summary", help="summarize the first layer tree delays in a test log")
    summary_command.add_argument("log", type=Path)
    args = parser.parse_args(argv)

    if args.command == "patch":
        patched = patch(args.file.read_text(), args.hold)
        if patched is None:
            print(f"{args.file} has no leak check this script knows", file=sys.stderr)
            return 1
        args.file.write_text(patched)
        print(f"Added the leak trace to {args.file}")
        return 0
    if args.command == "summary":
        lines = args.log.read_text(errors="replace").splitlines()
        print(new_web_view_summary(lines))
        print(first_commit_summary(lines))
        return 0
    parsed = parse(args.line)
    if parsed is None:
        return 1
    print(" ".join(parsed))
    return 0


if __name__ == "__main__":
    sys.exit(main())
