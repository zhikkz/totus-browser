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

    // MARK: - WebKit's switch

    func testWebRTCSwitch_turnsWebRTCOffAndOn() {
        let preferences = WKPreferences()
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), true)

        XCTAssertTrue(TotusWebRTCSwitch.setEnabled(false, in: preferences))
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), false)
        XCTAssertTrue(TotusWebRTCSwitch.setEnabled(true, in: preferences))
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), true)
    }

    func testWebRTCSwitch_withoutWebKitsProperty_usesItsFeature() {
        let preferences = WKPreferences()
        XCTAssertTrue(TotusWebRTCSwitch.setEnabled(false,
                                                   in: preferences,
                                                   setterName: "_totusMissingSetter:",
                                                   getterName: "_totusMissingGetter"))
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences, getterName: "_totusMissingGetter"), false)
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), false, "The feature is the same switch")
    }

    func testWebRTCSwitch_withNoWayIn_saysSo() {
        let preferences = WKPreferences()
        XCTAssertFalse(TotusWebRTCSwitch.setEnabled(false,
                                                    in: preferences,
                                                    setterName: "_totusMissingSetter:",
                                                    getterName: "_totusMissingGetter",
                                                    featureKey: "TotusMissingFeature"))
        XCTAssertNil(TotusWebRTCSwitch.isEnabled(in: preferences,
                                                 getterName: "_totusMissingGetter",
                                                 featureKey: "TotusMissingFeature"))
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), true)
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
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: workPreferences), false)
        XCTAssertTrue(workPreferences.isFraudulentWebsiteWarningEnabled)
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: defaultPreferences), true)
        XCTAssertFalse(defaultPreferences.isFraudulentWebsiteWarningEnabled)
        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: base), true, "The base is left alone")
        XCTAssertTrue(base.isFraudulentWebsiteWarningEnabled)
    }

    func testPreferences_followAChangedPolicy() {
        let registry = TotusWebPreferences(logger: MockLogger())
        let work = UUID()
        let preferences = registry.preferences(forProfile: work, policy: Self.proxied, base: WKPreferences())

        _ = registry.preferences(forProfile: work, policy: Self.open, base: WKPreferences())

        XCTAssertEqual(TotusWebRTCSwitch.isEnabled(in: preferences), true)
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

    func testPolicy_runsTheLeakGuardScriptOnlyWithAProxyAndWithoutWebRTC() {
        XCTAssertTrue(Self.proxied.runsLeakGuardScript)
        XCTAssertFalse(Self.open.runsLeakGuardScript)
        let calls = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: true, usesProxy: true)
        XCTAssertFalse(calls.runsLeakGuardScript, "The script would hide the WebRTC the profile allows")
        XCTAssertEqual(TotusPagePolicy.unknownProfile, Self.proxied)
        let profile = TotusProfile(name: "Work",
                                   color: .blue,
                                   proxy: TotusProxySettings(kind: .http, host: "proxy.example", port: 8080),
                                   warnsOfFraudulentWebsites: false)
        XCTAssertEqual(TotusPagePolicy(profile),
                       TotusPagePolicy(warnsOfFraudulentWebsites: false, allowsWebRTC: false, usesProxy: true))
    }

    // MARK: - Pages

    func testPage_withWebRTCOff_hasItInNoFrame() async throws {
        let off = WKWebViewConfiguration()
        let registry = TotusWebPreferences(logger: MockLogger())
        off.preferences = registry.preferences(forProfile: UUID(), policy: Self.proxied, base: off.preferences)
        let on = WKWebViewConfiguration()
        on.preferences = registry.preferences(forProfile: nil, policy: Self.open, base: on.preferences)

        let withoutWebRTC = try await webRTCInFrames(with: off)
        let withWebRTC = try await webRTCInFrames(with: on)

        XCTAssertEqual(withoutWebRTC, ["page": false, "blank frame": false])
        XCTAssertEqual(withWebRTC, ["page": true, "blank frame": true])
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

    /// Whether the page, and a blank frame it adds, which no user script runs in, have `RTCPeerConnection`.
    private func webRTCInFrames(with configuration: WKWebViewConfiguration) async throws -> [String: Bool] {
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let waiter = TotusWebPreferencesNavigationWaiter()
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.loadHTMLString("<!DOCTYPE html><body></body>", baseURL: URL(string: "https://totus.test/"))
        }
        let value = try await webView.callAsyncJavaScript(
            """
            const frame = document.createElement("iframe");
            document.body.appendChild(frame);
            return {"page": "RTCPeerConnection" in window, "blank frame": "RTCPeerConnection" in frame.contentWindow};
            """,
            contentWorld: .page)
        webView.navigationDelegate = nil
        return value as? [String: Bool] ?? [:]
    }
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
