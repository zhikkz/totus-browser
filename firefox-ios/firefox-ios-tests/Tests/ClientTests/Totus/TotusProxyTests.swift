// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Network
import WebKit
import XCTest

@testable import Client

/// Requests through real proxies on loopback: the URL sessions the app configures for a profile and the web views
/// of its website data store. The target's name exists nowhere but in the proxy, so a page only loads if the proxy,
/// not the device, resolved it.
@MainActor
final class TotusProxyTests: XCTestCase {
    private static let targetHost = "proxy-target.totus.test"
    private static let credential = TotusProxyCredential(username: "totus-user", password: "totus-password")

    private var target: TotusTestTarget!
    private var targetPort: UInt16 = 0
    private var proxy: TotusTestProxy?
    private var requestNumber = 0

    override func setUp() async throws {
        try await super.setUp()
        target = try TotusTestTarget()
        targetPort = try await target.start()
    }

    override func tearDown() async throws {
        proxy?.stop()
        proxy = nil
        target.stop()
        target = nil
        try await super.tearDown()
    }

    // MARK: - URL sessions

    func testSession_throughAnHTTPProxy() async throws {
        try await assertSessionUsesTheProxy(.http, credential: nil)
    }

    func testSession_throughAnHTTPProxyWithAPassword() async throws {
        try await assertSessionUsesTheProxy(.http, credential: Self.credential)
    }

    func testSession_throughASOCKS5Proxy() async throws {
        try await assertSessionUsesTheProxy(.socks5, credential: nil)
    }

    func testSession_throughASOCKS5ProxyWithAPassword() async throws {
        try await assertSessionUsesTheProxy(.socks5, credential: Self.credential)
    }

    func testSession_whenTheProxyStops_fails() async throws {
        let session = try await makeSession(.http, credential: nil)
        defer { session.invalidateAndCancel() }
        _ = try await session.data(from: nextTargetURL())
        let connections = target.connectionCount

        proxy?.stop()

        do {
            _ = try await session.data(from: nextTargetURL())
            XCTFail("The request must fail without the proxy")
        } catch {}
        XCTAssertEqual(target.connectionCount, connections)
    }

    func testSession_withTheWrongPassword_fails() async throws {
        let wrong = TotusProxyCredential(username: Self.credential.username, password: "wrong")
        let settings = try await startProxy(.socks5, credential: Self.credential)
        let configurations = TotusProxyConfigurations.configurations(for: .proxy(settings), credential: wrong)
        let session = makeSession(configurations: configurations)
        defer { session.invalidateAndCancel() }

        do {
            _ = try await session.data(from: nextTargetURL())
            XCTFail("The request must fail when the proxy refuses the password")
        } catch {}
        XCTAssertEqual(target.connectionCount, 0)
    }

    // MARK: - Web views

    func testWebView_throughAnHTTPProxy() async throws {
        try await assertWebViewUsesTheProxy(.http, credential: nil, isPrivate: false)
    }

    func testWebView_throughASOCKS5ProxyWithAPassword() async throws {
        try await assertWebViewUsesTheProxy(.socks5, credential: Self.credential, isPrivate: false)
    }

    func testPrivateWebView_throughTheProfilesProxy() async throws {
        try await assertWebViewUsesTheProxy(.socks5, credential: nil, isPrivate: true)
    }

    func testWebView_whenTheProxyStops_failsToLoad() async throws {
        let store = try await makeStore(.http, credential: nil, isPrivate: false)
        let title = try await load(nextTargetURL(), in: store)
        XCTAssertEqual(title, TotusTestTarget.title)
        let connections = target.connectionCount

        proxy?.stop()

        do {
            _ = try await load(nextTargetURL(), in: store)
            XCTFail("The page must not load without the proxy")
        } catch {}
        XCTAssertEqual(target.connectionCount, connections)
    }

    // MARK: - Helpers

    private func assertSessionUsesTheProxy(_ kind: TotusProxySettings.Kind,
                                           credential: TotusProxyCredential?,
                                           file: StaticString = #filePath,
                                           line: UInt = #line) async throws {
        let session = try await makeSession(kind, credential: credential)
        defer { session.invalidateAndCancel() }

        let (data, response) = try await session.data(from: nextTargetURL())

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, file: file, line: line)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(TotusTestTarget.title), file: file, line: line)
        XCTAssertEqual(proxy?.requestedHosts.first, Self.targetHost, file: file, line: line)
        XCTAssertEqual(target.connectionCount,
                       proxy?.forwardedCount,
                       "Every connection went through the proxy",
                       file: file,
                       line: line)
    }

    private func assertWebViewUsesTheProxy(_ kind: TotusProxySettings.Kind,
                                           credential: TotusProxyCredential?,
                                           isPrivate: Bool,
                                           file: StaticString = #filePath,
                                           line: UInt = #line) async throws {
        let store = try await makeStore(kind, credential: credential, isPrivate: isPrivate)

        let title = try await load(nextTargetURL(), in: store)

        XCTAssertEqual(title, TotusTestTarget.title, file: file, line: line)
        XCTAssertEqual(proxy?.requestedHosts.first, Self.targetHost, file: file, line: line)
        XCTAssertEqual(target.connectionCount,
                       proxy?.forwardedCount,
                       "Every connection went through the proxy",
                       file: file,
                       line: line)
    }

    private func startProxy(_ kind: TotusProxySettings.Kind,
                            credential: TotusProxyCredential?) async throws -> TotusProxySettings {
        let proxy = TotusTestProxy(kind: kind == .socks5 ? .socks5 : .httpConnect,
                                   targetPort: targetPort,
                                   credential: credential)
        self.proxy = proxy
        let port = try await proxy.start()
        return TotusProxySettings(kind: kind, host: "127.0.0.1", port: port, hasCredential: credential != nil)
    }

    /// A session configured for a profile whose proxy is a new test proxy.
    private func makeSession(_ kind: TotusProxySettings.Kind,
                             credential: TotusProxyCredential?) async throws -> URLSession {
        let settings = try await startProxy(kind, credential: credential)
        return makeSession(configurations: TotusProxyConfigurations.configurations(for: .proxy(settings),
                                                                                   credential: credential))
    }

    private func makeSession(configurations: [ProxyConfiguration]) -> URLSession {
        let routes = TotusProxyRoutes()
        let profileID = UUID()
        routes.setConfigurations(configurations, forProfile: profileID)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        _ = routes.configure(configuration, forProfile: profileID)
        return URLSession(configuration: configuration)
    }

    /// The website data store of a profile whose proxy is a new test proxy.
    private func makeStore(_ kind: TotusProxySettings.Kind,
                           credential: TotusProxyCredential?,
                           isPrivate: Bool) async throws -> WKWebsiteDataStore {
        let settings = try await startProxy(kind, credential: credential)
        let profileID = UUID()
        let stores = TotusWebsiteDataStores(makePersistentStore: { _ in .nonPersistent() },
                                            makeDefaultStore: { .nonPersistent() })
        stores.setProxyConfigurations(TotusProxyConfigurations.configurations(for: .proxy(settings),
                                                                              credential: credential),
                                      forProfile: profileID,
                                      forcingSessionReset: false)
        return stores.store(forProfile: profileID, isPrivate: isPrivate)
    }

    /// A different URL each time, so nothing comes from a cache.
    private func nextTargetURL() -> URL {
        requestNumber += 1
        return URL(string: "http://\(Self.targetHost):\(targetPort)/?request=\(requestNumber)")!
    }

    /// Loads `url` in a new web view and returns the page's title, or throws the navigation's error.
    private func load(_ url: URL, in store: WKWebsiteDataStore) async throws -> String? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let waiter = TotusNavigationWaiter()
        webView.navigationDelegate = waiter
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        try await waiter.wait()
        return webView.title
    }
}

/// Waits for a web view's navigation to finish or fail.
@MainActor
private final class TotusNavigationWaiter: NSObject, WKNavigationDelegate {
    private var result: Result<Void, Error>?
    private var continuation: CheckedContinuation<Result<Void, Error>, Never>?

    func wait() async throws {
        let outcome = await withCheckedContinuation { continuation in
            if let result = self.result {
                continuation.resume(returning: result)
            } else {
                self.continuation = continuation
            }
        }
        try outcome.get()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, Error>) {
        guard self.result == nil else { return }
        self.result = result
        continuation?.resume(returning: result)
        continuation = nil
    }
}
