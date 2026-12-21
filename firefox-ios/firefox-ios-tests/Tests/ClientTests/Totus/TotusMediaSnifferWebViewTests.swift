// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import WebKit
import XCTest

@testable import Client

/// The bundled media scripts and the sniffer in the real WebKit: what a page loads reaches the sniffer from the
/// collector's world, DRM marks the page protected and stops the collection at once, and neither the page's world nor
/// a message without the right token adds anything. The pages make no requests: the video does not preload, the fetch
/// is aborted before it starts and the XMLHttpRequest is never sent.
@MainActor
final class TotusMediaSnifferWebViewTests: XCTestCase {
    private static let baseURL = URL(string: "https://media.totus.test/")
    private static let timeout: TimeInterval = 20
    private static var collectorWorld: WKContentWorld {
        .world(name: TotusMediaSniffer.handlerName)
    }

    private var webView: WKWebView?
    private var sniffer: TotusMediaSniffer?
    private var handler: TotusMediaTestHandler?
    private var navigation: TotusMediaNavigationWatcher?
    private var eventName = ""
    private var nativeToken = ""

    override func setUp() async throws {
        try await super.setUp()
        let scripts = TotusMediaScripts()
        let sniffer = TotusMediaSniffer(nativeToken: scripts.nativeToken)
        let handler = TotusMediaTestHandler(sniffer: sniffer)
        let navigation = TotusMediaNavigationWatcher(sniffer: sniffer)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let userScripts = scripts.userScripts()
        XCTAssertEqual(userScripts.count, 2, "The bundled media scripts build")
        for script in userScripts {
            configuration.userContentController.addUserScript(script)
        }
        configuration.userContentController.addInCustomContentWorld(scriptMessageHandler: handler,
                                                                    name: TotusMediaSniffer.handlerName)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        webView.navigationDelegate = navigation
        self.webView = webView
        self.sniffer = sniffer
        self.handler = handler
        self.navigation = navigation
        eventName = scripts.eventName
        nativeToken = scripts.nativeToken
    }

    override func tearDown() async throws {
        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeAllScriptMessageHandlers()
            webView.configuration.userContentController.removeAllUserScripts()
        }
        sniffer?.onChange = nil
        webView = nil
        sniffer = nil
        handler = nil
        navigation = nil
        try await super.tearDown()
    }

    func testMedia_reachTheSnifferUntilThePageUsesDRM() async throws {
        let sniffer = try XCTUnwrap(sniffer)
        let handler = try XCTUnwrap(handler)
        let expected: Set<String> = [
            "file https://media.totus.test/movie.mp4",
            "hls https://media.totus.test/stream/master.m3u8",
            "dash https://media.totus.test/manifest.mpd",
        ]

        try await load(Self.mediaPage)
        let foundAll = await waitUntil("The page's media arrive") { mediaDescriptions($0.candidates) == expected }
        let media = sniffer.page
        let mediaSummary = summary()
        try await load(Self.protectedPage)
        let isProtected = await waitUntil("The page is protected") { $0.isProtected }
        try await flushMessages()
        try await postFromCollectorWorld(token: nativeToken, url: "https://media.totus.test/direct.mp4")
        try await flushMessages()
        print("TOTUS-MEDIA-SNIFFER media: \(mediaSummary) | protected: \(summary())")

        XCTAssertTrue(foundAll, mediaSummary)
        XCTAssertEqual(mediaDescriptions(media.candidates), expected, mediaSummary)
        XCTAssertTrue(media.candidates.allSatisfy(\.isFromMainFrame))
        XCTAssertFalse(media.isProtected)
        XCTAssertTrue(isProtected, summary())
        XCTAssertEqual(sniffer.page.protection, "encrypted")
        XCTAssertEqual(sniffer.page.candidates, [], "A protected page offers nothing")
        XCTAssertTrue(handler.received.contains("media https://media.totus.test/direct.mp4 (test)"),
                      "The app got a later message and kept nothing of it")
        XCTAssertFalse(handler.received.contains { $0.contains("/after.") }, "The collection stopped at once")
    }

    func testRequestMediaKeySystemAccess_marksThePageProtected() async throws {
        let sniffer = try XCTUnwrap(sniffer)
        let handler = try XCTUnwrap(handler)
        let webView = try XCTUnwrap(webView)
        try await load(Self.emptyPage)
        let hasEME = try await webView.callAsyncJavaScript(
            "return typeof navigator.requestMediaKeySystemAccess === 'function';",
            contentWorld: .page
        ) as? Bool ?? false
        try XCTSkipUnless(hasEME, "This WebKit has no requestMediaKeySystemAccess")

        try await load(Self.keySystemPage)
        let isProtected = await waitUntil("The page is protected") { $0.isProtected }
        try await flushMessages()
        print("TOTUS-MEDIA-SNIFFER requestMediaKeySystemAccess: \(summary())")

        XCTAssertTrue(isProtected, summary())
        XCTAssertEqual(sniffer.page.protection, "org.w3.clearkey")
        XCTAssertEqual(sniffer.page.candidates, [])
        XCTAssertTrue(handler.received.contains("media https://media.totus.test/first.m3u8 (fetch)"), summary())
        XCTAssertFalse(handler.received.contains { $0.contains("/after.") }, "The collection stopped at once")
    }

    func testBridge_thePageWorldCannotReachTheAppAndAWrongTokenIsIgnored() async throws {
        let sniffer = try XCTUnwrap(sniffer)
        let handler = try XCTUnwrap(handler)
        let webView = try XCTUnwrap(webView)
        try await load(Self.emptyPage)

        let reach = try await webView.callAsyncJavaScript(
            Self.pageWorldProbe,
            arguments: ["event": eventName, "nativeToken": nativeToken],
            contentWorld: .page
        ) as? String
        try await postFromCollectorWorld(token: "guess", url: "https://media.totus.test/wrong-token.m3u8")
        try await postFromCollectorWorld(token: nativeToken, url: "https://media.totus.test/sentinel.m3u8")
        let sentinelArrived = await waitUntil("The sentinel arrives") { !$0.candidates.isEmpty }
        try await flushMessages()
        print("TOTUS-MEDIA-SNIFFER bridge: page world \(reach ?? "no answer"); \(summary())")

        XCTAssertEqual(reach, "unreachable", "Only the collector's world has the handler")
        XCTAssertTrue(sentinelArrived, summary())
        XCTAssertEqual(sniffer.page.candidates.map(\.url.absoluteString), ["https://media.totus.test/sentinel.m3u8"])
        XCTAssertTrue(handler.received.contains("media https://media.totus.test/wrong-token.m3u8 (test)"),
                      "The wrong token reached the handler and the sniffer ignored it")
        XCTAssertFalse(handler.received.contains { $0.contains("forged") }, "The collector ignored the forged report")
    }

    // MARK: - Helpers

    private func load(_ html: String) async throws {
        let webView = try XCTUnwrap(webView)
        let navigation = try XCTUnwrap(navigation)
        let loaded = XCTestExpectation(description: "The page loads")
        navigation.expect(loaded)
        webView.loadHTMLString(html, baseURL: Self.baseURL)
        let result = await XCTWaiter().fulfillment(of: [loaded], timeout: Self.timeout)
        navigation.expect(nil)
        XCTAssertEqual(result, .completed, "The page loads in \(Self.timeout) s")
        XCTAssertNil(navigation.failure, "The page loads without an error")
    }

    /// Waits up to `timeout` for the sniffer's media to meet `condition`; returns whether they did.
    private func waitUntil(_ description: String, _ condition: @escaping (TotusPageMedia) -> Bool) async -> Bool {
        guard let sniffer else { return false }
        if condition(sniffer.page) { return true }
        let waiter = TotusMediaChangeWaiter(description: description, condition: condition)
        sniffer.onChange = { waiter.check($0) }
        let result = await XCTWaiter().fulfillment(of: [waiter.expectation], timeout: Self.timeout)
        sniffer.onChange = nil
        return result == .completed
    }

    /// Returns once what the collector's world posted before has reached the app: the reply comes after it.
    private func flushMessages() async throws {
        let webView = try XCTUnwrap(webView)
        _ = try await webView.callAsyncJavaScript("return true;", contentWorld: Self.collectorWorld)
    }

    private func postFromCollectorWorld(token: String, url: String) async throws {
        let webView = try XCTUnwrap(webView)
        _ = try await webView.callAsyncJavaScript(
            """
            window.webkit.messageHandlers.totusMedia.postMessage(
                { token, type: "media", url, mimeType: "", keySystem: "", source: "test" });
            return true;
            """,
            arguments: ["token": token, "url": url],
            contentWorld: Self.collectorWorld
        )
    }

    private func summary() -> String {
        let page = sniffer?.page ?? TotusPageMedia()
        let candidates = page.candidates.map { "\($0.kind.rawValue) \($0.url.absoluteString)" }
        return "candidates \(candidates), protection \(page.protection ?? "none"), "
            + "MediaSource \(page.usesMediaSource), received \(handler?.received ?? [])"
    }

    // MARK: - Pages

    private static let emptyPage = "<!DOCTYPE html><html><body></body></html>"

    private static let mediaPage = """
        <!DOCTYPE html>
        <html><body>
        <video src="movie.mp4" preload="none" muted></video>
        <script>
          fetch("stream/master.m3u8", { signal: AbortSignal.abort() }).catch(() => {});
          new XMLHttpRequest().open("GET", "manifest.mpd");
        </script>
        </body></html>
        """

    /// An encrypted event and EME first, then media that must not be collected.
    private static let protectedPage = """
        <!DOCTYPE html>
        <html><body>
        <video id="player" src="before.mp4" preload="none" muted></video>
        <script>
          document.getElementById("player").dispatchEvent(new Event("encrypted"));
          if (typeof navigator.requestMediaKeySystemAccess === "function") {
            navigator.requestMediaKeySystemAccess("org.w3.clearkey", [{ initDataTypes: ["cenc"] }]).catch(() => {});
          }
          const later = document.createElement("video");
          later.preload = "none";
          later.src = "after.mp4";
          document.body.appendChild(later);
          fetch("after.m3u8", { signal: AbortSignal.abort() }).catch(() => {});
          new XMLHttpRequest().open("GET", "after.mpd");
        </script>
        </body></html>
        """

    private static let keySystemPage = """
        <!DOCTYPE html>
        <html><body>
        <script>
          fetch("first.m3u8", { signal: AbortSignal.abort() }).catch(() => {});
          navigator.requestMediaKeySystemAccess("org.w3.clearkey", [{ initDataTypes: ["cenc"] }]).catch(() => {});
          fetch("after.m3u8", { signal: AbortSignal.abort() }).catch(() => {});
        </script>
        </body></html>
        """

    /// Whether the page's world sees the handler, then a report forged with the right event name and a wrong token.
    private static let pageWorldProbe = """
        const handlers = window.webkit && window.webkit.messageHandlers;
        const handler = handlers && handlers.totusMedia;
        if (handler) {
          handler.postMessage({ token: nativeToken, type: "media", url: "https://media.totus.test/page-world.m3u8",
            mimeType: "", keySystem: "", source: "page" });
        }
        const report = { token: "guess", type: "media", url: "https://media.totus.test/forged.m3u8", mimeType: "",
          keySystem: "", source: "forged" };
        document.dispatchEvent(new CustomEvent(event, { detail: JSON.stringify(report) }));
        return handler ? "reachable" : "unreachable";
        """
}

private func mediaDescriptions(_ candidates: [TotusMediaCandidate]) -> Set<String> {
    Set(candidates.map { "\($0.kind.rawValue) \($0.url.absoluteString)" })
}

/// Records what reaches the handler, then hands it to the sniffer as the tab's content script manager would.
@MainActor
private final class TotusMediaTestHandler: NSObject, WKScriptMessageHandler {
    private let sniffer: TotusMediaSniffer
    private(set) var received: [String] = []

    init(sniffer: TotusMediaSniffer) {
        self.sniffer = sniffer
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        let type = body["type"] as? String ?? "?"
        let url = body["url"] as? String ?? "?"
        let source = body["source"] as? String ?? "?"
        received.append("\(type) \(url) (\(source))")
        sniffer.userContentController(userContentController, didReceiveScriptMessage: message)
    }
}

/// Starts the sniffer over when the main frame commits, as the browser does, and fulfills the expectation of a load.
@MainActor
private final class TotusMediaNavigationWatcher: NSObject, WKNavigationDelegate {
    private let sniffer: TotusMediaSniffer
    private var expectation: XCTestExpectation?
    private(set) var failure: String?

    init(sniffer: TotusMediaSniffer) {
        self.sniffer = sniffer
    }

    func expect(_ expectation: XCTestExpectation?) {
        self.expectation = expectation
        if expectation != nil {
            failure = nil
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        sniffer.pageDidChange(to: webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        finish(failure: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        finish(failure: String(describing: error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        finish(failure: String(describing: error))
    }

    private func finish(failure: String?) {
        self.failure = failure
        expectation?.fulfill()
        expectation = nil
    }
}

@MainActor
private final class TotusMediaChangeWaiter {
    let expectation: XCTestExpectation
    private let condition: (TotusPageMedia) -> Bool

    init(description: String, condition: @escaping (TotusPageMedia) -> Bool) {
        expectation = XCTestExpectation(description: description)
        expectation.assertForOverFulfill = false
        self.condition = condition
    }

    func check(_ page: TotusPageMedia) {
        if condition(page) {
            expectation.fulfill()
        }
    }
}
