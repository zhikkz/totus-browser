// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import WebKit

/// The cookie store of a tab's web view, which requests made for the tab read and write.
@MainActor
protocol TotusCookieStoring: AnyObject {
    func allCookies() async -> [HTTPCookie]
    func setCookie(_ cookie: HTTPCookie) async
    func deleteCookie(_ cookie: HTTPCookie) async
}

extension WKHTTPCookieStore: TotusCookieStoring {}

/// The tab a request is made for: its profile, whether it is private, its cookie store and its User-Agent. The cookie
/// store is used on the main actor only.
struct TotusTabRequestContext: @unchecked Sendable {
    /// nil is the default profile; a profile that does not exist (`TotusProfile.unknownID`) cannot connect.
    let profileID: UUID?
    let isPrivate: Bool
    /// nil sends and keeps no cookies.
    let cookieStore: TotusCookieStoring?
    let userAgent: TotusRequestUserAgent
    /// The page, for a request of one of its resources (an image): only cookies of the page's site are sent and
    /// kept, as web views block third-party cookies. nil for a request that stands on its own, like a download.
    let page: URL?

    /// For a request made for no known tab: it cannot connect.
    static var unknown: TotusTabRequestContext {
        TotusTabRequestContext(profileID: TotusProfile.unknownID,
                               isPrivate: false,
                               cookieStore: nil,
                               userAgent: .standard,
                               page: nil)
    }
}

extension TotusTabRequestContext {
    /// The profile and cookies of the web view's website data store, and the web view's User-Agent unless
    /// `userAgent` is given.
    @MainActor
    init(webView: WKWebView,
         page: URL? = nil,
         userAgent: TotusRequestUserAgent? = nil,
         dataStores: TotusWebsiteDataStores = .shared) {
        let store = webView.configuration.websiteDataStore
        self.init(profileID: dataStores.profileID(of: store),
                  isPrivate: !store.isPersistent,
                  cookieStore: store.httpCookieStore,
                  userAgent: userAgent ?? .tab(customUserAgent: webView.customUserAgent),
                  page: page)
    }

    /// That of the tab's web view; without one, the tab's profile with no cookies.
    @MainActor
    init(tab: Tab, page: URL? = nil) {
        if let webView = tab.webView {
            self.init(webView: webView, page: page)
        } else {
            self.init(profileID: tab.totusProfileKey,
                      isPrivate: tab.isPrivate,
                      cookieStore: nil,
                      userAgent: tab.totusRequestUserAgent,
                      page: page)
        }
    }
}

/// The cookies of one session of requests made for a tab: a cookie storage of its own, filled from the tab's cookie
/// store. When the requests are done, the cookies their responses set or deleted are written back to the tab's
/// cookie store, as if the page had made them.
final class TotusRequestCookies: @unchecked Sendable {
    let storage: HTTPCookieStorage?
    private let cookieStore: TotusCookieStoring?
    private let site: String?
    private var loaded: [TotusCookieKey: HTTPCookie] = [:]

    init(cookieStore: TotusCookieStoring?, page: URL?) {
        storage = URLSessionConfiguration.ephemeral.httpCookieStorage
        storage?.cookieAcceptPolicy = .always
        self.cookieStore = cookieStore
        site = page.flatMap { $0.host }.map(Self.site(ofHost:))
    }

    @MainActor
    func load() async {
        guard let cookieStore, let storage else { return }
        for cookie in await cookieStore.allCookies() where isOfSite(cookie) {
            storage.setCookie(cookie)
        }
        loaded = current()
    }

    /// Writes the cookies the responses set, changed or deleted to the tab's cookie store.
    @MainActor
    func writeBack() async {
        guard let cookieStore else { return }
        let now = current()
        for (key, cookie) in now where loaded[key].map({ !TotusCookieKey.isSame($0, cookie) }) ?? true {
            await cookieStore.setCookie(cookie)
        }
        for (key, cookie) in loaded where now[key] == nil {
            await cookieStore.deleteCookie(cookie)
        }
        loaded = now
    }

    private func current() -> [TotusCookieKey: HTTPCookie] {
        let cookies = (storage?.cookies ?? []).filter(isOfSite)
        return Dictionary(cookies.map { (TotusCookieKey($0), $0) }, uniquingKeysWith: { _, last in last })
    }

    private func isOfSite(_ cookie: HTTPCookie) -> Bool {
        guard let site else { return true }
        let host = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return Self.site(ofHost: host) == site
    }

    /// The registrable domain of a host, such as example.co.uk for www.example.co.uk; the host itself when it has
    /// none.
    static func site(ofHost host: String) -> String {
        let host = host.lowercased()
        return URL(string: "https://\(host)/")?.baseDomain ?? host
    }
}

/// What tells one cookie from another in a cookie store.
struct TotusCookieKey: Hashable {
    let name: String
    let domain: String
    let path: String

    init(_ cookie: HTTPCookie) {
        name = cookie.name
        domain = cookie.domain.lowercased()
        path = cookie.path
    }

    static func isSame(_ lhs: HTTPCookie, _ rhs: HTTPCookie) -> Bool {
        lhs.value == rhs.value
            && lhs.expiresDate == rhs.expiresDate
            && lhs.isSecure == rhs.isSecure
            && lhs.isHTTPOnly == rhs.isHTTPOnly
            && lhs.sameSitePolicy == rhs.sameSitePolicy
    }
}

/// The HTTP cache of the requests made for each profile's tabs: on disk for its normal tabs, in memory for its
/// private tabs until private browsing ends. No profile shares another's.
final class TotusRequestCaches: @unchecked Sendable {
    static let shared = TotusRequestCaches()

    private struct Key: Hashable {
        let profileID: UUID
        let isPrivate: Bool
    }

    private static let memoryCapacity = 2 * 1024 * 1024
    private static let diskCapacity = 50 * 1024 * 1024

    private let lock = NSLock()
    private var caches: [Key: URLCache] = [:]
    private let directory: URL

    /// - Parameter directory: where each profile's cache goes, in a folder named after it.
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TotusRequests", isDirectory: true)
    }

    /// nil for a profile that does not exist, whose requests cannot connect. nil is the default profile.
    func cache(forProfile profileID: UUID?, isPrivate: Bool) -> URLCache? {
        let id = profileID ?? TotusProfile.defaultID
        guard id != TotusProfile.unknownID else { return nil }
        let key = Key(profileID: id, isPrivate: isPrivate)
        return lock.withLock {
            if let cache = caches[key] { return cache }
            let cache = isPrivate ? Self.memoryCache() : URLCache(memoryCapacity: Self.memoryCapacity,
                                                                  diskCapacity: Self.diskCapacity,
                                                                  directory: profileDirectory(id))
            caches[key] = cache
            return cache
        }
    }

    /// Clears the caches of a profile's normal and private tabs. nil is the default profile.
    func clear(profileID: UUID?) {
        let id = profileID ?? TotusProfile.defaultID
        let removed = lock.withLock {
            [false, true].compactMap { caches.removeValue(forKey: Key(profileID: id, isPrivate: $0)) }
        }
        removed.forEach { $0.removeAllCachedResponses() }
        try? FileManager.default.removeItem(at: profileDirectory(id))
    }

    func endPrivateBrowsing() {
        let removed = lock.withLock {
            let keys = caches.keys.filter(\.isPrivate)
            return keys.compactMap { caches.removeValue(forKey: $0) }
        }
        removed.forEach { $0.removeAllCachedResponses() }
    }

    func profileDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private static func memoryCache() -> URLCache {
        URLSessionConfiguration.ephemeral.urlCache ?? URLCache(memoryCapacity: memoryCapacity, diskCapacity: 0)
    }
}

/// What the requests of one session made for a tab need: its route, cookies and User-Agent.
struct TotusTabRequestSetup: Sendable {
    let route: TotusRoute
    let cookies: TotusRequestCookies
    let userAgent: TotusRequestUserAgent
    let network: TotusNetwork

    /// `request` with the tab's User-Agent. Throws, and the request must not be sent, when the profile's proxy changed
    /// after the session was configured or the User-Agent is not known.
    func prepare(_ request: URLRequest) async throws -> URLRequest {
        try await network.prepare(request, route: route, userAgent: userAgent)
    }
}

/// Prepares the sessions of requests the app makes for a tab (downloads, documents, Wallet passes, images, the
/// certificate of a page, the page's original HTML): the proxy of the tab's profile, a cookie storage of their own
/// kept in step with the tab's cookie store, the profile's cache and the tab's User-Agent. Nothing is shared with
/// other profiles, and a profile that does not exist gets a proxy that cannot be reached: nothing connects directly.
final class TotusTabRequests: @unchecked Sendable {
    static let shared = TotusTabRequests()

    private let routes: TotusProxyRoutes
    private let caches: TotusRequestCaches
    private let network: TotusNetwork

    init(routes: TotusProxyRoutes = .shared, caches: TotusRequestCaches = .shared, network: TotusNetwork = .shared) {
        self.routes = routes
        self.caches = caches
        self.network = network
    }

    /// Sets `configuration` up for requests made for the tab of `context`, with the tab's cookies loaded.
    @MainActor
    func configure(_ configuration: URLSessionConfiguration,
                   for context: TotusTabRequestContext) async -> TotusTabRequestSetup {
        let route = routes.configure(configuration, forProfile: context.profileID)
        let cookies = TotusRequestCookies(cookieStore: context.cookieStore, page: context.page)
        await cookies.load()
        configuration.httpCookieStorage = cookies.storage
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.urlCache = caches.cache(forProfile: context.profileID, isPrivate: context.isPrivate)
        return TotusTabRequestSetup(route: route, cookies: cookies, userAgent: context.userAgent, network: network)
    }

    /// Sends one request made for a tab and returns what came back, after writing the cookies it set back to the tab.
    @MainActor
    func data(for request: URLRequest,
              context: TotusTabRequestContext,
              configuration: URLSessionConfiguration = .ephemeralMPTCP) async throws -> (Data, URLResponse) {
        let setup = await configure(configuration, for: context)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let prepared = try await setup.prepare(request)
        do {
            let result = try await session.data(for: prepared)
            await setup.cookies.writeBack()
            return result
        } catch {
            await setup.cookies.writeBack()
            throw error
        }
    }
}
