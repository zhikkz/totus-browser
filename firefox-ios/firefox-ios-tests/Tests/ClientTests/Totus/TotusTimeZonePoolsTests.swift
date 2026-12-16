// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusTimeZonePoolsTests: XCTestCase {
    /// Five hours and 45 minutes ahead of UTC all year, so no system time zone a test runs in reads the same.
    private static let kathmandu = "Asia/Kathmandu"

    func testWebKit_canGiveAPoolATimeZone() throws {
        // Without it a profile with a time zone opens no page, so CI must fail as soon as an iOS version drops it.
        XCTAssertTrue(TotusTimeZonePools.isSupported, "WebKit has no _WKProcessPoolConfiguration.timeZoneOverride")
        let pool = try XCTUnwrap(TotusTimeZonePools.makePool(timeZone: Self.kathmandu))
        XCTAssertEqual(TotusTimeZonePools.timeZone(ofPool: pool), Self.kathmandu)
    }

    func testPool_isMadeOncePerKnownTimeZone() {
        let made = TotusMadePools()
        let pools = TotusTimeZonePools { timeZone in
            made.timeZones.append(timeZone)
            return NSObject()
        }

        let first = pools.pool(forTimeZone: Self.kathmandu)
        let again = pools.pool(forTimeZone: Self.kathmandu)
        _ = pools.pool(forTimeZone: "Europe/Paris")

        XCTAssertNotNil(first)
        XCTAssertTrue(first === again)
        XCTAssertNil(pools.pool(forTimeZone: "Mars/Olympus"))
        XCTAssertEqual(made.timeZones, [Self.kathmandu, "Europe/Paris"])
    }

    func testApply_withoutAPool_saysSo() {
        let pools = TotusTimeZonePools { _ in nil }
        let configuration = WKWebViewConfiguration()

        XCTAssertFalse(pools.apply(timeZone: Self.kathmandu, to: configuration))
        XCTAssertNil(TotusTimeZonePools.timeZone(of: configuration))
    }

    func testPagesFramesAndWorkers_readThePoolsTimeZone() async throws {
        let configuration = WKWebViewConfiguration()
        XCTAssertTrue(TotusTimeZonePools().apply(timeZone: Self.kathmandu, to: configuration))

        let zoned = try await evaluate(Self.zoneProbe, configuration: configuration)
        let system = try await evaluate(Self.zoneProbe, configuration: WKWebViewConfiguration())

        let expected = "\(Self.kathmandu) -345"
        XCTAssertEqual(zoned["page"], expected)
        XCTAssertEqual(zoned["frame"], expected)
        XCTAssertEqual(zoned["worker"], expected)
        XCTAssertEqual(zoned["text"]?.contains("GMT+0545"), true, zoned["text"] ?? "")
        XCTAssertNotEqual(system["page"], expected, "Other web views keep the system's time zone")
        XCTAssertEqual(system["worker"], system["page"])
    }

    func testRefusal_isForPagesOfAProfileWhoseTimeZoneTheWebViewDoesNotHave() throws {
        let prefs = MockProfilePrefs()
        prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let fingerprint = TotusFingerprint(prefs: prefs)
        let flagOff = MockProfilePrefs()
        flagOff.setBool(false, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let policy = TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                     allowsWebRTC: true,
                                     usesProxy: false,
                                     fingerprint: TotusFingerprintSettings(templateID: "iphone-16",
                                                                           seed: 1,
                                                                           timeZone: Self.kathmandu))
        let page = URL(string: "https://example.com/")
        let zoned = WKWebViewConfiguration()
        TotusTimeZonePools().apply(timeZone: Self.kathmandu, to: zoned)

        let refusal = try XCTUnwrap(TotusPageRefusal(webView: WKWebView(),
                                                     url: page,
                                                     policy: policy,
                                                     fingerprint: fingerprint))

        XCTAssertEqual(refusal.reason, .timeZoneNotSet(Self.kathmandu))
        XCTAssertEqual(refusal.logDescription, "the web view does not have the profile's time zone Asia/Kathmandu")
        XCTAssertTrue(refusal.alert.message?.contains(Self.kathmandu) == true)
        XCTAssertNil(TotusPageRefusal(webView: WKWebView(frame: .zero, configuration: zoned),
                                      url: page,
                                      policy: policy,
                                      fingerprint: fingerprint))
        XCTAssertNil(TotusPageRefusal(webView: WKWebView(),
                                      url: page,
                                      policy: policy,
                                      fingerprint: TotusFingerprint(prefs: flagOff)),
                     "With the fingerprint feature off the profile has no time zone")
    }

    // MARK: - Helpers

    private func evaluate(_ probe: String, configuration: WKWebViewConfiguration) async throws -> [String: String] {
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let waiter = TotusTimeZoneNavigationWaiter()
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.loadHTMLString("<!DOCTYPE html><body></body>", baseURL: URL(string: "https://zone.totus.test/"))
        }
        let value = try await webView.callAsyncJavaScript(probe, contentWorld: .page)
        webView.navigationDelegate = nil
        return try XCTUnwrap(value as? [String: String])
    }

    /// The time zone and the offset in minutes `Date` gives, in the page, a frame and a worker.
    private static let zoneProbe = """
        const describe = scope => scope.Intl.DateTimeFormat().resolvedOptions().timeZone + " "
            + new scope.Date(Date.UTC(2026, 0, 15, 12)).getTimezoneOffset();
        const frame = document.createElement("iframe");
        frame.srcdoc = "<p>frame</p>";
        const loaded = new Promise(resolve => { frame.onload = resolve; });
        document.body.appendChild(frame);
        await loaded;
        const source = "const d = " + describe.toString() + "; postMessage(d(self));";
        const worker = await Promise.race([
            new Promise(resolve => {
                new Worker(URL.createObjectURL(new Blob([source]))).onmessage = event => resolve(event.data);
            }),
            new Promise(resolve => setTimeout(() => resolve("no answer"), 5000))
        ]);
        return {
            page: describe(window),
            frame: describe(frame.contentWindow),
            worker,
            text: new Date(Date.UTC(2026, 0, 15, 12)).toString()
        };
        """
}

@MainActor
private final class TotusMadePools {
    var timeZones: [String] = []
}

@MainActor
private final class TotusTimeZoneNavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func wait(_ start: () -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            start()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
