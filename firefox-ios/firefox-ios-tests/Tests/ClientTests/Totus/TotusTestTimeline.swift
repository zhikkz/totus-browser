// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

/// The principal class of the ClientTests bundle, named in its Info.plist. It prints when each test starts and ends,
/// and each time the main thread takes `stallThreshold` or longer to answer, so CI can show what held up a test
/// that missed a short wait (scripts/totus/ci/timeline.py).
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
        Self.startWatchdog()
    }

    /// Writes each line with one unbuffered write, so the system log lines on the same output cannot split it.
    static func log(_ event: String, at date: Date = Date()) {
        let line = "\(prefix) \(String(format: "%.3f", date.timeIntervalSince1970)) \(event)\n"
        try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
    }

    private static func startWatchdog() {
        let thread = Thread {
            while true {
                let answered = DispatchSemaphore(value: 0)
                let sent = Date()
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + stallThreshold) == .timedOut {
                    answered.wait()
                    log("stall \(Int(Date().timeIntervalSince(sent) * 1000))ms", at: sent)
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        thread.name = "TotusTestTimeline"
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
