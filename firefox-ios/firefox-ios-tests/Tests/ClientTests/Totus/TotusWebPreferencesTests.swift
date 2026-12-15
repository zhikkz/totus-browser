// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusWebPreferencesTests: XCTestCase {
    private static let proxied = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: false, usesProxy: true)
    private static let open = TotusPagePolicy(warnsOfFraudulentWebsites: false, allowsWebRTC: true, usesProxy: false)

    // MARK: - WebKit's switches

    func testSwitches_existInThisWebKit() {
        // Without them a profile with a proxy opens no page, so CI must fail as soon as an iOS version drops one.
        XCTAssertTrue(TotusWebKitSwitch.webRTC.exists, "WKPreferences has no _peerConnectionEnabled")
        XCTAssertTrue(TotusWebKitSwitch.webTransport.exists, "WebKit has no WebTransportEnabled feature")
    }

    func testSwitches_turnTheirFeatureOffAndOn() {
        for webKitSwitch in [TotusWebKitSwitch.webRTC, .webTransport] {
            let preferences = WKPreferences()
            XCTAssertTrue(webKitSwitch.setEnabled(true, in: preferences), webKitSwitch.name)
            XCTAssertEqual(webKitSwitch.isEnabled(in: preferences), true, webKitSwitch.name)

            XCTAssertTrue(webKitSwitch.setEnabled(false, in: preferences), webKitSwitch.name)
            XCTAssertEqual(webKitSwitch.isEnabled(in: preferences), false, webKitSwitch.name)
            XCTAssertNotEqual(webKitSwitch.isEnabled(in: WKPreferences()), false, "Only these preferences change")
        }
    }

    func testSwitch_withNoWayIn_saysSo() {
        let missing = [
            TotusWebKitSwitch(name: "Missing", access: .property(getter: "_totusMissing", setter: "_setTotusMissing:")),
            TotusWebKitSwitch(name: "Missing", access: .feature(key: "TotusMissingFeature"))
        ]
        for webKitSwitch in missing {
            let preferences = WKPreferences()
            XCTAssertFalse(webKitSwitch.exists)
            XCTAssertFalse(webKitSwitch.setEnabled(false, in: preferences))
            XCTAssertNil(webKitSwitch.isEnabled(in: preferences))
        }
    }

    // MARK: - Each profile's preferences

    func testPreferences_areAPerProfileCopyOfTheBase() {
        let base = WKPreferences()
        base.javaScriptCanOpenWindowsAutomatically = true
        let registry = TotusWebPreferences(logger: MockLogger())
        let work = UUID()

        let workPreferences = registry.preferences(forProfile: work, policy: Self.proxied, base: base)
        let defaultPreferences = registry.preferences(forProfile: nil, policy: Self.open, base: base)

        XCTAssertFalse(workPreferences === base)
        XCTAssertFalse(workPreferences === defaultPreferences)
        XCTAssertTrue(registry.preferences(forProfile: work, policy: Self.proxied, base: base) === workPreferences)
        XCTAssertTrue(registry.preferences(forProfile: TotusProfile.defaultID, policy: Self.open, base: base)
                      === defaultPreferences)
        XCTAssertTrue(workPreferences.javaScriptCanOpenWindowsAutomatically)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: workPreferences), false)
        XCTAssertTrue(workPreferences.isFraudulentWebsiteWarningEnabled)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: defaultPreferences), true)
        XCTAssertFalse(defaultPreferences.isFraudulentWebsiteWarningEnabled)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: base), true, "The base is left alone")
        XCTAssertTrue(base.isFraudulentWebsiteWarningEnabled)
    }

    func testPreferences_followAChangedPolicy() {
        let registry = TotusWebPreferences(logger: MockLogger())
        let work = UUID()
        let preferences = registry.preferences(forProfile: work, policy: Self.proxied, base: WKPreferences())

        _ = registry.preferences(forProfile: work, policy: Self.open, base: WKPreferences())

        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: preferences), true)
        XCTAssertFalse(preferences.isFraudulentWebsiteWarningEnabled)
    }

    func testForEach_changesEveryProfilesPreferences() {
        let registry = TotusWebPreferences(logger: MockLogger())
        let first = registry.preferences(forProfile: UUID(), policy: Self.proxied, base: WKPreferences())
        let second = registry.preferences(forProfile: nil, policy: Self.open, base: WKPreferences())

        registry.forEach { $0.javaScriptCanOpenWindowsAutomatically = true }

        XCTAssertTrue(first.javaScriptCanOpenWindowsAutomatically)
        XCTAssertTrue(second.javaScriptCanOpenWindowsAutomatically)
    }

    func testPolicy_withAProxy_hasNoWebRTCOrWebTransportAndRunsTheLeakGuard() {
        XCTAssertTrue(Self.proxied.runsLeakGuardScript)
        XCTAssertFalse(Self.proxied.allowsWebTransport)
        XCTAssertFalse(Self.open.runsLeakGuardScript)
        XCTAssertTrue(Self.open.allowsWebTransport)
        let asked = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: true, usesProxy: true)
        XCTAssertFalse(asked.allowsWebRTC, "A proxy turns WebRTC off whatever is asked")
        XCTAssertEqual(TotusPagePolicy.unknownProfile, Self.proxied)
        let profile = TotusProfile(name: "Work",
                                   color: .blue,
                                   proxy: TotusProxySettings(kind: .http, host: "proxy.example", port: 8080),
                                   warnsOfFraudulentWebsites: false,
                                   webRTC: .allowed)
        XCTAssertEqual(TotusPagePolicy(profile),
                       TotusPagePolicy(warnsOfFraudulentWebsites: false, allowsWebRTC: false, usesProxy: true))
    }

    func testSwitchesLeftOn_areThoseAProxyNeedsOffThatAreOn() {
        let preferences = WKPreferences()
        TotusWebKitSwitch.webRTC.setEnabled(true, in: preferences)
        TotusWebKitSwitch.webTransport.setEnabled(true, in: preferences)
        XCTAssertEqual(Self.proxied.switchesLeftOn(in: preferences), [.webRTC, .webTransport])
        XCTAssertEqual(Self.open.switchesLeftOn(in: preferences), [])

        let registry = TotusWebPreferences(logger: MockLogger())
        let applied = registry.preferences(forProfile: UUID(), policy: Self.proxied, base: preferences)
        XCTAssertEqual(Self.proxied.switchesLeftOn(in: applied), [])
    }

    func testRefusal_isForPagesOfAProxiedProfileWithASwitchLeftOn() throws {
        let configuration = WKWebViewConfiguration()
        TotusWebKitSwitch.webRTC.setEnabled(true, in: configuration.preferences)
        TotusWebKitSwitch.webTransport.setEnabled(false, in: configuration.preferences)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let page = URL(string: "https://example.com/")

        let refusal = try XCTUnwrap(TotusPageRefusal(webView: webView, url: page, policy: Self.proxied))

        XCTAssertEqual(refusal.reason, .switchesLeftOn([.webRTC]))
        XCTAssertEqual(refusal.logDescription, "WebKit cannot turn off WebRTC in a proxied profile")
        XCTAssertTrue(refusal.alert.message?.contains("WebRTC") == true)
        XCTAssertNil(TotusPageRefusal(webView: webView, url: page, policy: Self.open))
        XCTAssertNil(TotusPageRefusal(webView: webView, url: URL(string: "about:blank"), policy: Self.proxied))
        XCTAssertNil(TotusPageRefusal(webView: webView,
                                      url: URL(string: "internal://local/about/home"),
                                      policy: Self.proxied))
        TotusWebKitSwitch.webRTC.setEnabled(false, in: configuration.preferences)
        XCTAssertNil(TotusPageRefusal(webView: webView, url: page, policy: Self.proxied))
    }

    // MARK: - Pages

    func testPage_ofAProxiedProfile_hasNoWebRTCOrWebTransportInAnyFrameOrWorker() async throws {
        let off = WKWebViewConfiguration()
        let registry = TotusWebPreferences(logger: MockLogger())
        off.preferences = registry.preferences(forProfile: UUID(), policy: Self.proxied, base: off.preferences)
        let on = WKWebViewConfiguration()
        on.preferences = registry.preferences(forProfile: nil, policy: Self.open, base: on.preferences)

        let proxied = try await apisInFrames(with: off)
        let direct = try await apisInFrames(with: on)

        let frames = ["page", "blank frame", "source frame", "markup frame", "nested frame"]
        for frame in frames {
            XCTAssertEqual(proxied[frame], "", "\(frame) has \(proxied[frame] ?? "no answer")")
            XCTAssertTrue(direct[frame]?.contains("RTCPeerConnection") == true, "\(frame): \(direct[frame] ?? "")")
            XCTAssertTrue(direct[frame]?.contains("WebTransport") == true, "\(frame): \(direct[frame] ?? "")")
        }
        XCTAssertEqual(proxied["worker"], "")
        let directWorker = Set((direct["worker"] ?? "").split(separator: ",").map(String.init))
        XCTAssertTrue(directWorker.isSuperset(of: ["RTCDataChannel", "WebTransport"]), direct["worker"] ?? "no answer")
    }

    func testUserScripts_ofAProfileWithAProxy_includeTheLeakGuard() {
        let unknownStore = WKWebViewConfiguration()
        unknownStore.websiteDataStore = .nonPersistent()
        let proxied = WKWebView(frame: .zero, configuration: unknownStore)
        let defaultStore = WKWebViewConfiguration()
        defaultStore.websiteDataStore = TotusWebsiteDataStores.shared.store(forProfile: nil, isPrivate: false)
        let direct = WKWebView(frame: .zero, configuration: defaultStore)
        XCTAssertFalse(TotusProfileManager.shared.pagePolicy(inProfile: nil).usesProxy)

        UserScriptManager.shared.injectUserScriptsIntoWebView(proxied,
                                                              nightMode: false,
                                                              noImageMode: false,
                                                              backgroundAudio: false,
                                                              isProxyEnabled: false)
        UserScriptManager.shared.injectUserScriptsIntoWebView(direct,
                                                              nightMode: false,
                                                              noImageMode: false,
                                                              backgroundAudio: false,
                                                              isProxyEnabled: false)

        let guardSource = "proxyLeakGuard"
        XCTAssertTrue(proxied.configuration.userContentController.userScripts.contains {
            $0.source.contains(guardSource)
        }, "A store no profile has is treated as a profile with a proxy")
        XCTAssertFalse(direct.configuration.userContentController.userScripts.contains {
            $0.source.contains(guardSource)
        })
    }

    // MARK: - Helpers

    /// The WebRTC and WebTransport interfaces of the page, of the frames it adds (blank, `srcdoc`, written as markup
    /// and one inside another, which no user script runs in until they load), and of a worker, as a comma-separated
    /// list for each.
    private func apisInFrames(with configuration: WKWebViewConfiguration) async throws -> [String: String] {
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let waiter = TotusWebPreferencesNavigationWaiter()
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.loadHTMLString("<!DOCTYPE html><body></body>", baseURL: URL(string: "https://totus.test/"))
        }
        let value = try await webView.callAsyncJavaScript(Self.apisProbe, contentWorld: .page)
        webView.navigationDelegate = nil
        return value as? [String: String] ?? [:]
    }

    private static let apisProbe = """
        const names = scope => Object.getOwnPropertyNames(scope)
            .filter(name => /^(webkit)?RTC|^WebTransport/.test(name) && !/^RTC(Encoded|RtpScript|Transform)/.test(name))
            .sort().join();
        const blank = document.createElement("iframe");
        document.body.appendChild(blank);
        const source = document.createElement("iframe");
        source.srcdoc = "<p>frame</p>";
        document.body.appendChild(source);
        const holder = document.createElement("div");
        holder.innerHTML = "<iframe></iframe>";
        document.body.appendChild(holder);
        const nested = blank.contentDocument.createElement("iframe");
        blank.contentDocument.body.appendChild(nested);
        const workerSource = "postMessage(Object.getOwnPropertyNames(self).filter(n => /^(webkit)?RTC|^WebTransport/"
            + ".test(n) && !/^RTC(Encoded|RtpScript|Transform)/.test(n)).sort().join())";
        const worker = await Promise.race([
            new Promise(resolve => {
                new Worker(URL.createObjectURL(new Blob([workerSource]))).onmessage = event => resolve(event.data);
            }),
            new Promise(resolve => setTimeout(() => resolve("no answer"), 5000))
        ]);
        return {
            "page": names(window),
            "blank frame": names(blank.contentWindow),
            "source frame": names(source.contentWindow),
            "markup frame": names(holder.firstChild.contentWindow),
            "nested frame": names(nested.contentWindow),
            "worker": worker
        };
        """
}

@MainActor
private final class TotusWebPreferencesNavigationWaiter: NSObject, WKNavigationDelegate {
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
