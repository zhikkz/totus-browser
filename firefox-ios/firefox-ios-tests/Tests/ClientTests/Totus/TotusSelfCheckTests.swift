// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusSelfCheckTests: XCTestCase {
    private let placeholder = TotusSelfCheckHandler.stringsPlaceholder

    // MARK: - The page

    func testPage_putsTheStringsInPlaceOfThePlaceholder() throws {
        let page = try XCTUnwrap(TotusSelfCheckHandler.page(from: "a = \(placeholder);",
                                                            strings: ["title": "Check", "end": "</script>"]))

        XCTAssertEqual(page, #"a = {"end":"<\/script>","title":"Check"};"#)
    }

    func testPage_withoutExactlyOnePlaceholder_isNone() {
        XCTAssertNil(TotusSelfCheckHandler.page(from: "a = 1;", strings: [:]))
        XCTAssertNil(TotusSelfCheckHandler.page(from: "\(placeholder) \(placeholder)", strings: [:]))
    }

    func testStrings_areThoseOfThePage() throws {
        let template = try XCTUnwrap(TotusSelfCheckHandler.bundledTemplate())
        let used = Set(matches(of: #"strings\.([A-Za-z]+)"#, in: template))

        XCTAssertEqual(Set(TotusSelfCheckHandler.strings.keys), used)
        XCTAssertFalse(TotusSelfCheckHandler.strings.values.contains { $0.isEmpty || $0.hasPrefix("SelfCheck.") })
    }

    func testResponse_isTheBundledPageThatConnectsNowhere() throws {
        let url = try XCTUnwrap(TotusSelfCheckHandler.url)
        let (response, data) = try XCTUnwrap(TotusSelfCheckHandler().response(forRequest: URLRequest(url: url),
                                                                              useOldErrorPage: false))
        let page = String(decoding: data, as: UTF8.self)
        let headers = try XCTUnwrap(response as? HTTPURLResponse)

        XCTAssertEqual(headers.statusCode, 200)
        XCTAssertEqual(headers.value(forHTTPHeaderField: "Content-Type"), "text/html; charset=utf-8")
        XCTAssertTrue(headers.value(forHTTPHeaderField: "Content-Security-Policy")?.hasPrefix("default-src 'none';")
                      == true)
        XCTAssertFalse(page.contains(placeholder))
        XCTAssertTrue(page.contains(#""title":"\#(TotusStrings.SelfCheck.title)""#))
        XCTAssertFalse(page.contains("<script src"))
        XCTAssertEqual(url.absoluteString, "internal://local/totus/self-check")
    }

    func testResponse_withoutItsTemplate_isNone() throws {
        let url = try XCTUnwrap(TotusSelfCheckHandler.url)

        XCTAssertNil(TotusSelfCheckHandler { nil }.response(forRequest: URLRequest(url: url), useOldErrorPage: false))
    }

    // MARK: - What it finds

    func testPage_inAProfileWithAProxy_findsEverythingOff() async throws {
        let result = try await check(policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                             allowsWebRTC: true,
                                                             usesProxy: true))

        XCTAssertEqual(result.verdict, TotusStrings.SelfCheck.allOff, result.details)
        XCTAssertFalse(result.details.contains("yes") || result.details.contains("unknown"), result.details)
        XCTAssertEqual(result.candidates, "")
    }

    func testPage_inAProfileThatConnectsDirectly_findsWebRTCAndWebTransport() async throws {
        let result = try await check(policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                             allowsWebRTC: true,
                                                             usesProxy: false))

        XCTAssertEqual(result.verdict,
                       TotusStrings.SelfCheck.someOn.replacingOccurrences(of: "%@", with: "WebRTC + WebTransport"),
                       result.details)
        XCTAssertFalse(result.details.contains(" no") || result.details.contains("unknown"), result.details)
    }

    // MARK: - Helpers

    private struct Result {
        let verdict: String
        let details: String
        let candidates: String
    }

    /// Opens the page the way a tab of a profile with the policy does and waits for its findings.
    private func check(policy: TotusPagePolicy) async throws -> Result {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(InternalSchemeHandler(), forURLScheme: InternalURL.scheme)
        configuration.preferences = TotusWebPreferences(logger: MockLogger())
            .preferences(forProfile: UUID(), policy: policy, base: configuration.preferences)
        InternalSchemeHandler.responders[TotusSelfCheckHandler.path] = TotusSelfCheckHandler()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let url = try XCTUnwrap(TotusSelfCheckHandler.url)
        webView.load(PrivilegedRequest(url: url) as URLRequest)

        let read = """
            const text = id => document.getElementById(id)?.textContent ?? "";
            return [text("webrtc-verdict"), text("webrtc-details"), text("webrtc-candidates")];
            """
        for _ in 0..<300 {
            let values = try? await webView.callAsyncJavaScript(read, contentWorld: .page) as? [String]
            if let values, values.count == 3, !values[1].isEmpty {
                return Result(verdict: values[0], details: values[1], candidates: values[2])
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("The self-check page did not finish")
        return Result(verdict: "", details: "", candidates: "")
    }

    private func matches(of pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}
