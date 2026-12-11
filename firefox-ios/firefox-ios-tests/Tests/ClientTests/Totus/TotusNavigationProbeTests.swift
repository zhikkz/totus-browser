// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import OSLog
import WebKit
import XCTest

/// Measures, inside the app, what signed builds without the web-browser entitlement spend before a page loads, and
/// whether pages can register a service worker. Each test prints `TotusProbe:` lines for CI: when each navigation
/// step happened, what the app's own log said about AuthKit and single sign-on meanwhile, and the web view's
/// single sign-on settings.
@MainActor
final class TotusNavigationProbeTests: XCTestCase {
    private var server: TotusLocalHTTPServer!

    override func setUp() async throws {
        try await super.setUp()
        server = try TotusLocalHTTPServer()
        try await server.start()
        server.setPage(.init(body: "<!DOCTYPE html><title>probe</title><p>probe</p>"), at: "/page")
        server.setPage(.init(body: Self.serviceWorkerPage), at: "/service-worker.html")
        server.setPage(.init(body: "self.addEventListener('fetch', () => {});",
                             headers: ["Content-Type": "text/javascript"]), at: "/service-worker.js")
    }

    override func tearDown() async throws {
        server.stop()
        server = nil
        try await super.tearDown()
    }

    func testNavigationSteps_areTimedAndTheLogAroundThemIsPrinted() async throws {
        let start = Date()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let recorder = TotusNavigationRecorder()
        webView.navigationDelegate = recorder
        for number in 1...4 {
            let begun = Date()
            webView.load(URLRequest(url: server.url("/page?visit=\(number)")))
            let outcome = await recorder.waitForEnd(timeout: 60)
            Self.report("navigation \(number): \(outcome) after \(Self.seconds(since: begun))")
            for (step, time) in recorder.takeSteps() {
                Self.report("  \(step) at +\(String(format: "%.3f", time.timeIntervalSince(begun))) s")
            }
        }
        printLog(since: start)
        printSingleSignOnSelectors()
    }

    func testServiceWorkerRegistration_isReported() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let recorder = TotusNavigationRecorder()
        webView.navigationDelegate = recorder
        webView.load(URLRequest(url: server.url("/service-worker.html")))
        let outcome = await recorder.waitForEnd(timeout: 60)
        var result = webView.title ?? ""
        let deadline = Date().addingTimeInterval(15)
        while !result.hasPrefix("sw:") || result == "sw:pending", Date() < deadline {
            try await Task.sleep(nanoseconds: 200_000_000)
            result = webView.title ?? ""
        }
        Self.report("service worker page: \(outcome); \(result)")
        Self.report("service worker script requested: \(server.requests.contains("/service-worker.js"))")
    }

    func testPasskeySupport_isReported() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let recorder = TotusNavigationRecorder()
        webView.navigationDelegate = recorder
        webView.load(URLRequest(url: server.url("/page")))
        let outcome = await recorder.waitForEnd(timeout: 60)
        let result = try await webView.callAsyncJavaScript("""
            if (typeof PublicKeyCredential === "undefined") { return "PublicKeyCredential is undefined"; }
            try {
                const available = await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable();
                return "platform authenticator available: " + available;
            } catch (error) {
                return "platform authenticator check failed: " + error.name;
            }
            """, contentWorld: .page)
        Self.report("passkeys on a local page (\(outcome)): \(result.map { "\($0)" } ?? "nil")")
    }

    private static let serviceWorkerPage = """
        <!DOCTYPE html>
        <title>sw:pending</title>
        <script>
        function done(result) { document.title = result; }
        if (!("serviceWorker" in navigator)) {
            done("sw:unavailable");
        } else {
            navigator.serviceWorker.register("/service-worker.js").then(
                function () { done("sw:registered"); },
                function (error) { done("sw:error: " + error.name + ": " + error.message); });
        }
        </script>
        """

    /// Prints this process's log entries since `start` that concern AuthKit or single sign-on, and how many entries
    /// each subsystem, category and sending library wrote.
    private func printLog(since start: Date) {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(at: store.position(date: start)) else {
            Self.report("the log could not be read")
            return
        }
        var counts: [String: Int] = [:]
        var shown = 0
        for case let entry as OSLogEntryLog in entries {
            let source = "\(entry.subsystem)/\(entry.category) from \(entry.sender)"
            counts[source, default: 0] += 1
            let text = "\(source) \(entry.composedMessage)".lowercased()
            let relevant = ["authkit", "authorized", "appsso", "soauthorization", "/nto ", "gsa.apple"]
                .contains { text.contains($0) }
            if relevant, shown < 60 {
                shown += 1
                let time = String(format: "%.3f", entry.date.timeIntervalSince(start))
                Self.report("log +\(time) s \(source): \(entry.composedMessage.prefix(300))")
            }
        }
        for (source, count) in counts.sorted(by: { $0.value > $1.value }).prefix(30) {
            Self.report("log count \(count): \(source)")
        }
    }

    /// Prints the selectors of the web view's classes that mention single sign-on or authorization.
    private func printSingleSignOnSelectors() {
        let classes: [AnyClass] = [WKPreferences.self, WKWebViewConfiguration.self, WKWebsiteDataStore.self,
                                   WKWebView.self]
        for type in classes {
            var count: UInt32 = 0
            guard let methods = class_copyMethodList(type, &count) else { continue }
            let names = (0..<Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) }
                .filter { $0.contains("SSO") || $0.contains("Authoriz") }
            free(methods)
            Self.report("selectors of \(NSStringFromClass(type)): \(names.sorted().joined(separator: ", "))")
        }
    }

    private static func seconds(since date: Date) -> String {
        String(format: "%.3f s", Date().timeIntervalSince(date))
    }

    private static func report(_ line: String) {
        print("TotusProbe: \(line)")
    }
}

/// Records when each step of a web view's navigations happens.
@MainActor
private final class TotusNavigationRecorder: NSObject, WKNavigationDelegate {
    private var steps: [(String, Date)] = []
    private var outcome: String?
    private var continuation: CheckedContinuation<String, Never>?

    /// Waits until the current navigation finishes or fails, and says which.
    func waitForEnd(timeout: TimeInterval) async -> String {
        let timer = Task { @MainActor [weak self] in
            guard (try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))) != nil else { return }
            self?.end("timed out")
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            if let outcome {
                self.outcome = nil
                continuation.resume(returning: outcome)
            } else {
                self.continuation = continuation
            }
        }
    }

    func takeSteps() -> [(String, Date)] {
        defer { steps = [] }
        return steps
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        steps.append(("action policy asked", Date()))
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        steps.append(("provisional navigation started", Date()))
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        steps.append(("response policy asked", Date()))
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        steps.append(("committed", Date()))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        steps.append(("finished", Date()))
        end("finished")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        end("failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        end("failed before commit: \(error.localizedDescription)")
    }

    private func end(_ result: String) {
        guard let continuation else {
            if outcome == nil, result != "timed out" { outcome = result }
            return
        }
        self.continuation = nil
        continuation.resume(returning: result)
    }
}
