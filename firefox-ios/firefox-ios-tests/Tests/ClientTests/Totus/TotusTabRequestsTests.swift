// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Network
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusTabRequestsTests: XCTestCase {
    private static let targetHost = "proxy-target.totus.test"

    private var cachesRoot: URL!
    private var caches: TotusRequestCaches!
    private var target: TotusTestTarget?
    private var proxy: TotusTestProxy?

    override func setUp() async throws {
        try await super.setUp()
        cachesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("totus-\(UUID().uuidString)")
        caches = TotusRequestCaches(directory: cachesRoot)
    }

    override func tearDown() async throws {
        proxy?.stop()
        proxy = nil
        target?.stop()
        target = nil
        caches = nil
        try? FileManager.default.removeItem(at: cachesRoot)
        cachesRoot = nil
        try await super.tearDown()
    }

    // MARK: - Cookies

    func testCookies_ofAPagesResource_areThoseOfItsSite_andChangesGoBack() async throws {
        let store = FakeCookieStore(cookies: [
            try cookie("keep", domain: ".example.com"),
            try cookie("change", domain: "example.com"),
            try cookie("remove", domain: "www.example.com"),
            try cookie("other", domain: "other.test"),
        ])
        let cookies = TotusRequestCookies(cookieStore: store, page: URL(string: "https://www.example.com/page"))
        await cookies.load()
        let storage = try XCTUnwrap(cookies.storage)
        XCTAssertEqual(Set(storage.cookies?.map(\.name) ?? []), ["keep", "change", "remove"])

        storage.setCookie(try cookie("change", domain: "example.com", value: "2"))
        storage.deleteCookie(try XCTUnwrap(storage.cookies?.first { $0.name == "remove" }))
        storage.setCookie(try cookie("new", domain: "example.com"))
        storage.setCookie(try cookie("tracker", domain: "tracker.test"))
        await cookies.writeBack()

        XCTAssertEqual(store.saved.map(\.name).sorted(), ["change", "new"])
        XCTAssertEqual(store.deleted.map(\.name), ["remove"])
        XCTAssertEqual(store.cookies.first { $0.name == "change" }?.value, "2")
        XCTAssertNil(store.cookies.first { $0.name == "tracker" }, "Third-party cookies are not kept")

        await cookies.writeBack()
        XCTAssertEqual(store.saved.count, 2, "Nothing changed since the last write")
        XCTAssertEqual(store.deleted.count, 1)
    }

    func testCookies_ofARequestOnItsOwn_areAllTheTabs() async throws {
        let store = FakeCookieStore(cookies: [try cookie("a", domain: "example.com"),
                                              try cookie("b", domain: "other.test")])
        let cookies = TotusRequestCookies(cookieStore: store, page: nil)
        await cookies.load()
        XCTAssertEqual(Set(cookies.storage?.cookies?.map(\.name) ?? []), ["a", "b"])

        await cookies.writeBack()
        XCTAssertTrue(store.saved.isEmpty)
        XCTAssertTrue(store.deleted.isEmpty)
    }

    func testCookies_withoutAStore_areNone() async throws {
        let cookies = TotusRequestCookies(cookieStore: nil, page: nil)
        await cookies.load()
        cookies.storage?.setCookie(try cookie("a", domain: "example.com"))
        await cookies.writeBack()
        XCTAssertNotNil(cookies.storage)
    }

    func testSite_isTheRegistrableDomain() {
        XCTAssertEqual(TotusRequestCookies.site(ofHost: "WWW.Example.co.uk"), "example.co.uk")
        XCTAssertEqual(TotusRequestCookies.site(ofHost: "a.b.example.com"), "example.com")
        XCTAssertEqual(TotusRequestCookies.site(ofHost: "localhost"), "localhost")
    }

    // MARK: - Caches

    func testCaches_belongToOneProfile_andPrivateOnesStayInMemory() async throws {
        let work = UUID()
        let workCache = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: false))
        let homeCache = try XCTUnwrap(caches.cache(forProfile: nil, isPrivate: false))
        let workPrivate = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: true))
        let homePrivate = try XCTUnwrap(caches.cache(forProfile: nil, isPrivate: true))

        XCTAssertTrue(caches.cache(forProfile: work, isPrivate: false) === workCache)
        XCTAssertTrue(caches.cache(forProfile: TotusProfile.defaultID, isPrivate: false) === homeCache)
        XCTAssertFalse(workCache === homeCache)
        XCTAssertFalse(workPrivate === homePrivate)
        XCTAssertEqual(workPrivate.diskCapacity, 0)
        XCTAssertNil(caches.cache(forProfile: TotusProfile.unknownID, isPrivate: false))

        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://example.com/image.png")))
        let response = try cachedResponse(for: request)
        for cache in [workCache, workPrivate] {
            cache.storeCachedResponse(response, for: request)
            for _ in 0..<50 where cache.cachedResponse(for: request) == nil {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertNotNil(cache.cachedResponse(for: request))
        }
        XCTAssertNil(homeCache.cachedResponse(for: request))
        XCTAssertNil(homePrivate.cachedResponse(for: request))
    }

    func testClear_removesTheProfilesCachesOnly() throws {
        let work = UUID()
        let workCache = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: false))
        let workPrivate = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: true))
        let homeCache = try XCTUnwrap(caches.cache(forProfile: nil, isPrivate: false))
        try FileManager.default.createDirectory(at: caches.profileDirectory(work), withIntermediateDirectories: true)

        caches.clear(profileID: work)

        XCTAssertFalse(FileManager.default.fileExists(atPath: caches.profileDirectory(work).path))
        XCTAssertFalse(caches.cache(forProfile: work, isPrivate: false) === workCache)
        XCTAssertFalse(caches.cache(forProfile: work, isPrivate: true) === workPrivate)
        XCTAssertTrue(caches.cache(forProfile: nil, isPrivate: false) === homeCache)
    }

    func testEndPrivateBrowsing_dropsThePrivateCaches() throws {
        let work = UUID()
        let workCache = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: false))
        let workPrivate = try XCTUnwrap(caches.cache(forProfile: work, isPrivate: true))

        caches.endPrivateBrowsing()

        XCTAssertTrue(caches.cache(forProfile: work, isPrivate: false) === workCache)
        XCTAssertFalse(caches.cache(forProfile: work, isPrivate: true) === workPrivate)
    }

    // MARK: - Sessions

    func testConfigure_setsTheProfilesProxyCookiesAndCache() async throws {
        let routes = TotusProxyRoutes()
        let work = UUID()
        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: work)
        let requests = TotusTabRequests(routes: routes, caches: caches, network: TotusNetwork())
        let configuration = URLSessionConfiguration.ephemeral

        let setup = await requests.configure(configuration, for: makeContext(profileID: work, cookieStore: nil))

        XCTAssertEqual(setup.route.profileID, work)
        XCTAssertEqual(configuration.proxyConfigurations.count, 1)
        XCTAssertTrue(configuration.httpCookieStorage === setup.cookies.storage)
        XCTAssertFalse(configuration.httpCookieStorage === HTTPCookieStorage.shared)
        XCTAssertTrue(configuration.httpShouldSetCookies)
        XCTAssertTrue(configuration.urlCache === caches.cache(forProfile: work, isPrivate: false))
        XCTAssertFalse(configuration.urlCache === URLCache.shared)
        XCTAssertNil(configuration.urlCredentialStorage)
    }

    func testConfigure_forAnUnknownProfile_cannotConnect() async {
        let requests = TotusTabRequests(routes: TotusProxyRoutes(), caches: caches, network: TotusNetwork())
        let configuration = URLSessionConfiguration.ephemeral

        _ = await requests.configure(configuration, for: .unknown)

        XCTAssertEqual(configuration.proxyConfigurations.map(\.allowFailover), [false])
        XCTAssertNil(configuration.urlCache)
    }

    func testData_goesThroughTheProfilesProxy_withTheTabsCookies_andKeepsTheOnesSet() async throws {
        let (requests, work) = try await startProxy(headers: ["Set-Cookie: fromServer=1; Path=/"])
        let dataStore = WKWebsiteDataStore.nonPersistent()
        await dataStore.httpCookieStore.setCookie(try cookie("fromTab", domain: Self.targetHost))

        let context = makeContext(profileID: work, cookieStore: dataStore.httpCookieStore)
        let (data, _) = try await requests.data(for: URLRequest(url: targetURL()),
                                                context: context,
                                                configuration: Self.configuration())

        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(TotusTestTarget.title))
        XCTAssertEqual(proxy?.requestedHosts.first, Self.targetHost)
        let head = try XCTUnwrap(target?.requestHeads.last).lowercased()
        XCTAssertTrue(head.contains("cookie: fromtab=1"), head)
        XCTAssertTrue(head.contains("user-agent: totustab/1"), head)
        let kept = await dataStore.httpCookieStore.allCookies()
        XCTAssertEqual(kept.first { $0.name == "fromServer" }?.value, "1")
    }

    func testData_whenTheProxyStops_failsWithoutConnectingDirectly() async throws {
        let (requests, work) = try await startProxy(headers: [])
        let context = makeContext(profileID: work, cookieStore: nil)
        _ = try await requests.data(for: URLRequest(url: targetURL()),
                                    context: context,
                                    configuration: Self.configuration())
        let connections = try XCTUnwrap(target?.connectionCount)

        proxy?.stop()

        do {
            _ = try await requests.data(for: URLRequest(url: targetURL()),
                                        context: context,
                                        configuration: Self.configuration())
            XCTFail("The request must fail without the proxy")
        } catch {}
        XCTAssertEqual(target?.connectionCount, connections)
    }

    func testData_forAnUnknownProfile_fails() async throws {
        let (requests, _) = try await startProxy(headers: [])

        do {
            _ = try await requests.data(for: URLRequest(url: targetURL()),
                                        context: makeContext(profileID: TotusProfile.unknownID, cookieStore: nil),
                                        configuration: Self.configuration())
            XCTFail("A profile that does not exist cannot connect")
        } catch {}
        XCTAssertEqual(target?.connectionCount, 0)
        XCTAssertEqual(proxy?.requestedHosts.count, 0)
    }

    // MARK: - Helpers

    private static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return configuration
    }

    /// Starts the target and an HTTP proxy for a new profile; requests for the profile go through it.
    private func startProxy(headers: [String]) async throws -> (TotusTabRequests, UUID) {
        let target = try TotusTestTarget(headers: headers)
        self.target = target
        let targetPort = try await target.start()
        let proxy = TotusTestProxy(kind: .httpConnect, targetPort: targetPort)
        self.proxy = proxy
        let port = try await proxy.start()
        let settings = TotusProxySettings(kind: .http, host: "127.0.0.1", port: port, hasCredential: false)
        let routes = TotusProxyRoutes()
        let work = UUID()
        routes.setConfigurations(TotusProxyConfigurations.configurations(for: .proxy(settings), credential: nil),
                                 forProfile: work)
        return (TotusTabRequests(routes: routes, caches: caches, network: TotusNetwork()), work)
    }

    /// A different URL each time; the proxy sends every host to the target.
    private func targetURL() -> URL {
        URL(string: "http://\(Self.targetHost)/?request=\(UUID().uuidString)")!
    }

    private func makeContext(profileID: UUID?, cookieStore: TotusCookieStoring?) -> TotusTabRequestContext {
        TotusTabRequestContext(profileID: profileID,
                               isPrivate: false,
                               cookieStore: cookieStore,
                               userAgent: .tab(customUserAgent: "TotusTab/1"),
                               page: nil)
    }

    private func cookie(_ name: String, domain: String, value: String = "1") throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/"]))
    }

    private func cachedResponse(for request: URLRequest) throws -> CachedURLResponse {
        let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url),
                                                     statusCode: 200,
                                                     httpVersion: "HTTP/1.1",
                                                     headerFields: ["Cache-Control": "max-age=3600"]))
        return CachedURLResponse(response: response, data: Data("image".utf8))
    }
}

@MainActor
private final class FakeCookieStore: TotusCookieStoring {
    private(set) var cookies: [HTTPCookie]
    private(set) var saved: [HTTPCookie] = []
    private(set) var deleted: [HTTPCookie] = []

    init(cookies: [HTTPCookie]) {
        self.cookies = cookies
    }

    func allCookies() async -> [HTTPCookie] {
        cookies
    }

    func setCookie(_ cookie: HTTPCookie) async {
        saved.append(cookie)
        cookies.removeAll { TotusCookieKey($0) == TotusCookieKey(cookie) }
        cookies.append(cookie)
    }

    func deleteCookie(_ cookie: HTTPCookie) async {
        deleted.append(cookie)
        cookies.removeAll { TotusCookieKey($0) == TotusCookieKey(cookie) }
    }
}
