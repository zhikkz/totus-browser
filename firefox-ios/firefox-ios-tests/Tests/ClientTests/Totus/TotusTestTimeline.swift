// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

/// Started by `TotusTestBundle`; the baseline workflow makes it the principal class of upstream's ClientTests. It prints
/// when each test starts and ends, each time the main thread takes `stallThreshold` or longer to answer, and each time
/// a detached task takes that long to start (a task stall: Swift's shared threads were all busy), so CI can show what
/// held up a test that missed a short wait (scripts/totus/ci/timeline.py).
@objc(TotusTestTimeline)
final class TotusTestTimeline: NSObject {
    static let prefix = "TotusTimeline:"
    static let stallThreshold: TimeInterval = 0.5

    override init() {
        super.init()
        if Thread.isMainThread {
            MainActor.assumeIsolated { TotusTestTimelineObserver.register() }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { TotusTestTimelineObserver.register() }
            }
        }
        Self.startWatchdog(named: "TotusTestTimeline", event: "stall") { answered in
            DispatchQueue.main.async { answered.signal() }
        }
        Self.startWatchdog(named: "TotusTestTimeline.tasks", event: "taskstall") { answered in
            Task.detached(priority: .userInitiated) { answered.signal() }
        }
    }

    /// Marks the end of a step of the running test: timeline.py shows the steps of the longest tests.
    static func step(_ name: String) {
        log("step \(name)")
    }

    /// Writes each line with one unbuffered write, so the system log lines on the same output cannot split it.
    static func log(_ event: String, at date: Date = Date()) {
        let line = "\(prefix) \(String(format: "%.3f", date.timeIntervalSince1970)) \(event)\n"
        try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
    }

    /// Every 0.1 s, has `send` signal a semaphore from elsewhere, and logs `event` when that takes `stallThreshold`
    /// or longer.
    private static func startWatchdog(named name: String,
                                      event: String,
                                      send: @escaping @Sendable (DispatchSemaphore) -> Void) {
        let thread = Thread {
            while true {
                let answered = DispatchSemaphore(value: 0)
                let sent = Date()
                send(answered)
                if answered.wait(timeout: .now() + stallThreshold) == .timedOut {
                    answered.wait()
                    log("\(event) \(Int(Date().timeIntervalSince(sent) * 1000))ms", at: sent)
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}

@MainActor
private final class TotusTestTimelineObserver: NSObject, @preconcurrency XCTestObservation {
    static func register() {
        XCTestObservationCenter.shared.addTestObserver(TotusTestTimelineObserver())
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        TotusTestTimeline.log("start \(testCase.name)")
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        TotusTestTimeline.log("end \(testCase.name)")
    }
}
