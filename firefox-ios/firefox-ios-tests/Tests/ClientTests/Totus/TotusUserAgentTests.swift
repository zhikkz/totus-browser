// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import UIKit
import XCTest

@testable import Client

final class TotusUserAgentTests: XCTestCase {
    private let suiteName = "TotusUserAgentTests"
    private let systemBuild = "Version 26.1 (Build 23B85)"
    private let applicationName = TotusUserAgent.applicationName(safariVersion: "26.1")
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: - Safari's strings

    func testSafariVersion_isMajorAndMinor() {
        XCTAssertEqual(TotusUserAgent.safariVersion(OperatingSystemVersion(majorVersion: 26, minorVersion: 0,
                                                                           patchVersion: 1)), "26.0")
        XCTAssertEqual(TotusUserAgent.safariVersion(OperatingSystemVersion(majorVersion: 18, minorVersion: 4,
                                                                           patchVersion: 0)), "18.4")
    }

    func testApplicationNames_areSafaris() {
        XCTAssertEqual(applicationName, "Version/26.1 Mobile/15E148 Safari/604.1")
        XCTAssertEqual(TotusUserAgent.desktopApplicationName(safariVersion: "26.1"), "Version/26.1 Safari/605.1.15")
    }

    func testDesktopUserAgent_isMacSafari() {
        let version = TotusUserAgent.safariVersion(ProcessInfo.processInfo.operatingSystemVersion)
        let expected = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + "Version/\(version) Safari/605.1.15"

        XCTAssertEqual(UserAgent.desktopUserAgent(), expected)
        XCTAssertTrue(UserAgent.isDesktop(ua: UserAgent.desktopUserAgent()))
    }

    func testWantsDesktop_followsTheDeviceAndTheToggle() {
        XCTAssertFalse(TotusUserAgent.wantsDesktop(changedUserAgent: false, isPad: false))
        XCTAssertTrue(TotusUserAgent.wantsDesktop(changedUserAgent: true, isPad: false))
        XCTAssertTrue(TotusUserAgent.wantsDesktop(changedUserAgent: false, isPad: true))
        XCTAssertFalse(TotusUserAgent.wantsDesktop(changedUserAgent: true, isPad: true))
    }

    @MainActor
    func testTabUserAgent_isSetForTheDesktopSiteBeforeTheFirstRequest() throws {
        let url = try XCTUnwrap(URL(string: "https://www.example.org/page"))
        XCTAssertNil(Tab.totusCustomUserAgent(for: url, isPrivate: true, isPad: false))
        XCTAssertEqual(Tab.totusCustomUserAgent(for: url, isPrivate: true, isPad: true), UserAgent.desktopUserAgent())
        XCTAssertNil(Tab.totusCustomUserAgent(for: nil, isPrivate: true, isPad: false))
        XCTAssertEqual(Tab.totusCustomUserAgent(for: nil, isPrivate: true, isPad: true), UserAgent.desktopUserAgent())

        Tab.ChangeUserAgent.updateDomainList(forUrl: url, isChangedUA: true, isPrivate: true)
        defer { Tab.ChangeUserAgent.updateDomainList(forUrl: url, isChangedUA: false, isPrivate: true) }
        XCTAssertEqual(Tab.totusCustomUserAgent(for: url, isPrivate: true, isPad: false), UserAgent.desktopUserAgent())
        XCTAssertNil(Tab.totusCustomUserAgent(for: url, isPrivate: true, isPad: true))
    }

    @MainActor
    func testTabRequests_sendWhatTheTabsWebViewSends() async throws {
        let profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        defer { DependencyHelperMock().reset() }
        let tab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        let webView = TabWebView(frame: .zero,
                                 configuration: .init(),
                                 windowUUID: .XCTestDefaultUUID,
                                 certStore: profile.certStore)
        tab.webView = webView
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent(),
                                                          standard: UserAgent.desktopUserAgent()))

        let mobile = try await network.userAgent(tab.totusRequestUserAgent)
        webView.customUserAgent = UserAgent.desktopUserAgent()
        let desktop = try await network.userAgent(tab.totusRequestUserAgent)

        XCTAssertEqual(mobile, webKitUserAgent())
        XCTAssertEqual(desktop, UserAgent.desktopUserAgent())
    }

    func testEveryUserAgent_isSafarisWithoutFirefox() {
        let userAgents = [
            UserAgent.syncUserAgent,
            UserAgent.tokenServerClientUserAgent,
            UserAgent.fxaUserAgent,
            UserAgent.waybackUserAgent,
            UserAgent.defaultClientUserAgent,
            UserAgent.desktopUserAgent(),
            UserAgent.mobileUserAgent(),
            UserAgent.getUserAgent(),
            UserAgent.getUserAgent(domain: "www.google.com", platform: .Desktop),
            UserAgent.getUserAgent(domain: "mozilla.org", platform: .Desktop),
            UserAgent.getUserAgent(domain: "roku.com", platform: .Mobile),
            UserAgent.oppositeUserAgent(domain: "example.com")
        ]

        for userAgent in userAgents {
            XCTAssertFalse(userAgent.lowercased().contains("firefox"), userAgent)
            XCTAssertFalse(userAgent.contains("FxiOS"), userAgent)
            XCTAssertTrue(userAgent.hasPrefix("Mozilla/5.0 ("), userAgent)
            XCTAssertTrue(userAgent.hasSuffix(" " + TotusUserAgent.applicationName)
                          || userAgent.hasSuffix(" " + TotusUserAgent.desktopApplicationName), userAgent)
        }
    }

    func testClientUserAgents_matchTheWebViews() {
        XCTAssertEqual(UserAgent.fxaUserAgent, UserAgent.getUserAgent())
        XCTAssertEqual(UserAgent.syncUserAgent, UserAgent.getUserAgent())
        XCTAssertEqual(UserAgent.defaultClientUserAgent, UserAgent.getUserAgent())
    }

    func testMobileUserAgent_usesTheUserAgentReadFromWebKit() throws {
        let shared = try XCTUnwrap(UserDefaults(suiteName: AppInfo.sharedContainerIdentifier))
        let previous = shared.object(forKey: TotusUserAgentCache.key)
        defer { shared.set(previous, forKey: TotusUserAgentCache.key) }
        let learned = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + TotusUserAgent.applicationName

        TotusUserAgentCache().store(learned, device: "iPhone")

        XCTAssertEqual(UserAgent.mobileUserAgent(), learned)
        XCTAssertEqual(UserAgent.getUserAgent(domain: "", platform: .Mobile), learned)
    }

    // MARK: - Cache

    func testCache_returnsTheStoredUserAgent() {
        let subject = createCache()

        XCTAssertTrue(subject.store(webKitUserAgent(), device: "iPhone"))

        XCTAssertEqual(subject.mobile, webKitUserAgent())
        XCTAssertFalse(subject.needsUpdate(device: "iPhone"))
    }

    func testCache_isEmptyAfterASystemUpdate() {
        createCache().store(webKitUserAgent(), device: "iPhone")

        let subject = createCache(systemBuild: "Version 26.2 (Build 23C55)")

        XCTAssertNil(subject.mobile)
        XCTAssertTrue(subject.needsUpdate(device: "iPhone"))
    }

    func testCache_isEmptyForAnotherApplicationName() {
        createCache().store(webKitUserAgent(), device: "iPhone")

        let subject = createCache(applicationName: TotusUserAgent.applicationName(safariVersion: "26.2"))

        XCTAssertNil(subject.mobile)
    }

    func testCache_refusesAUserAgentWithoutTheApplicationName() {
        let subject = createCache()

        XCTAssertFalse(subject.store("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 "
                                     + "(KHTML, like Gecko) Mobile/15E148", device: "iPhone"))

        XCTAssertNil(subject.mobile)
    }

    func testCache_needsUpdateOnAnotherDevice() {
        let subject = createCache()
        subject.store(webKitUserAgent(), device: "iPhone")

        XCTAssertTrue(subject.needsUpdate(device: "iPad"))
    }

    // MARK: - Identity

    func testIdentity_returnsTheCachedUserAgentWithoutAskingWebKit() async throws {
        let cache = createCache()
        cache.store(webKitUserAgent(), device: "iPhone")
        let reader = StubReader(answers: [])

        let userAgent = try await createIdentity(cache: cache, reader: reader).mobileUserAgent()

        XCTAssertEqual(userAgent, webKitUserAgent())
        let reads = await reader.reads
        XCTAssertEqual(reads, 0)
    }

    func testIdentity_readsAndStoresWhenTheCacheIsEmpty() async throws {
        let cache = createCache()
        let reader = StubReader(answers: [webKitUserAgent()])

        let userAgent = try await createIdentity(cache: cache, reader: reader).mobileUserAgent()

        XCTAssertEqual(userAgent, webKitUserAgent())
        XCTAssertEqual(cache.mobile, webKitUserAgent())
    }

    func testIdentity_callersWaitForOneRead() async throws {
        let reader = StubReader(answers: [webKitUserAgent()], delay: 0.2)
        let identity = createIdentity(cache: createCache(), reader: reader)

        async let first = identity.mobileUserAgent()
        async let second = identity.mobileUserAgent()
        let userAgents = try await [first, second]

        XCTAssertEqual(userAgents, [webKitUserAgent(), webKitUserAgent()])
        let reads = await reader.reads
        XCTAssertEqual(reads, 1)
    }

    func testIdentity_asksAgainAfterNoAnswer() async throws {
        let reader = StubReader(answers: [nil, webKitUserAgent()])

        let userAgent = try await createIdentity(cache: createCache(), reader: reader).mobileUserAgent()

        XCTAssertEqual(userAgent, webKitUserAgent())
        let reads = await reader.reads
        XCTAssertEqual(reads, 2)
    }

    func testIdentity_throwsWhenWebKitNeverAnswers() async {
        let cache = createCache()
        let reader = StubReader(answers: [nil, nil, nil])

        do {
            _ = try await createIdentity(cache: cache, reader: reader).mobileUserAgent()
            XCTFail("returned a User-Agent WebKit did not report")
        } catch {
            XCTAssertEqual(error as? TotusNetworkError, .userAgentUnavailable)
        }
        let reads = await reader.reads
        XCTAssertEqual(reads, 3)
        XCTAssertNil(cache.mobile)
    }

    func testIdentity_refusesAUserAgentWithoutTheApplicationName() async {
        let template = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko)"
        let reader = StubReader(answers: [template, template, template])

        do {
            _ = try await createIdentity(cache: createCache(), reader: reader).mobileUserAgent()
            XCTFail("accepted a User-Agent WebKit did not generate for Totus")
        } catch {
            XCTAssertEqual(error as? TotusNetworkError, .userAgentUnavailable)
        }
    }

    func testIdentity_readsAgainOnAnotherDevice() async throws {
        let cache = createCache()
        cache.store(webKitUserAgent(), device: "iPhone")
        let iPad = webKitUserAgent().replacingOccurrences(of: "(iPhone; CPU iPhone OS", with: "(iPad; CPU OS")
        let reader = StubReader(answers: [iPad])

        let userAgent = try await createIdentity(cache: cache, device: "iPad", reader: reader).mobileUserAgent()

        XCTAssertEqual(userAgent, iPad)
    }

    func testIdentity_withADesktopStandard_sendsItForRequestsOfNoTab() async throws {
        let cache = createCache()
        cache.store(webKitUserAgent(), device: "iPad")
        let identity = TotusUserAgentIdentity(cache: cache,
                                              device: "iPad",
                                              standardDesktopUserAgent: UserAgent.desktopUserAgent(),
                                              read: { nil })

        let standard = try await identity.standardUserAgent()
        let mobile = try await identity.mobileUserAgent()

        XCTAssertEqual(standard, UserAgent.desktopUserAgent())
        XCTAssertEqual(mobile, webKitUserAgent())
    }

    func testIdentity_withoutADesktopStandard_sendsTheMobileUserAgentForRequestsOfNoTab() async throws {
        let reader = StubReader(answers: [webKitUserAgent()])

        let standard = try await createIdentity(cache: createCache(), reader: reader).standardUserAgent()

        XCTAssertEqual(standard, webKitUserAgent())
    }

    func testIdentity_forAnIPad_sendsTheDesktopUserAgentForRequestsOfNoTab() async throws {
        let standard = try await TotusUserAgentIdentity.forDevice(model: "iPad", isPad: true).standardUserAgent()

        XCTAssertEqual(standard, UserAgent.desktopUserAgent())
    }

    @MainActor
    func testLearner_readsMobileSafarisUserAgentFromWebKit() async throws {
        let started = Date()

        let read = await TotusUserAgentLearner.read(timeout: 120)

        // How long WebKit takes to answer, for the CI log: starting its web content process once took over
        // 30 s on a busy runner, where the test host cannot hold WebKit's process assertions.
        print("TotusUserAgentLearner: WebKit answered in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        let userAgent = try XCTUnwrap(read, "WebKit did not report its User-Agent")
        XCTAssertTrue(userAgent.hasPrefix("Mozilla/5.0 (\(UIDevice.current.model); CPU "), userAgent)
        XCTAssertTrue(userAgent.hasSuffix(" like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                                          + TotusUserAgent.applicationName), userAgent)
    }

    // MARK: - Requests outside web views

    func testNetwork_withoutAnIdentity_throws() async {
        do {
            _ = try await TotusNetwork().prepare(URLRequest(url: pageURL), route: directRoute())
            XCTFail("prepared a request without a User-Agent")
        } catch {
            XCTAssertEqual(error as? TotusNetworkError, .userAgentUnavailable)
        }
    }

    func testNetwork_prepareSetsTheUserAgent() async throws {
        var request = URLRequest(url: pageURL)
        request.setValue("Totus/1 CFNetwork/3826 Darwin/25.0", forHTTPHeaderField: "User-Agent")
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        let prepared = try await network.prepare(request, route: directRoute())

        XCTAssertEqual(prepared.value(forHTTPHeaderField: "User-Agent"), webKitUserAgent())
    }

    func testNetwork_forNoTab_sendsTheStandardUserAgent() async throws {
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent(),
                                                          standard: UserAgent.desktopUserAgent()))

        let prepared = try await network.prepare(URLRequest(url: pageURL), route: directRoute())

        XCTAssertEqual(prepared.value(forHTTPHeaderField: "User-Agent"), UserAgent.desktopUserAgent())
    }

    func testNetwork_forATabWithACustomUserAgent_sendsIt() async throws {
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        let prepared = try await network.prepare(URLRequest(url: pageURL),
                                                 route: directRoute(),
                                                 userAgent: .tab(customUserAgent: UserAgent.desktopUserAgent()))

        XCTAssertEqual(prepared.value(forHTTPHeaderField: "User-Agent"), UserAgent.desktopUserAgent())
    }

    func testNetwork_forATabWithoutACustomUserAgent_sendsWebKitsMobileOne() async throws {
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent(),
                                                          standard: UserAgent.desktopUserAgent()))

        let fromNil = try await network.userAgent(.tab(customUserAgent: nil))
        let fromEmpty = try await network.userAgent(.tab(customUserAgent: ""))

        XCTAssertEqual(fromNil, webKitUserAgent())
        XCTAssertEqual(fromEmpty, webKitUserAgent())
    }

    func testNetwork_afterTheProxyChanged_throws() async {
        let routes = TotusProxyRoutes()
        routes.setConfigurations([], forProfile: nil)
        let route = routes.configure(.ephemeral, forProfile: nil)
        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: nil)
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        do {
            _ = try await network.prepare(URLRequest(url: pageURL), route: route)
            XCTFail("prepared a request for a session whose proxy is out of date")
        } catch {
            XCTAssertEqual(error as? TotusNetworkError, .proxyChanged)
        }
    }

    func testDataTask_sendsTheUserAgent() async throws {
        let (session, route) = recordingSession()
        let finished = expectation(description: "request finished")
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        session.totusDataTask(with: URLRequest(url: pageURL), route: route, network: network) { _, _, error in
            XCTAssertNil(error)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 10)
        let requests = TotusRecordingURLProtocol.recorder.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "User-Agent"), webKitUserAgent())
    }

    func testDataTask_forATab_sendsItsUserAgent() async throws {
        let (session, route) = recordingSession()
        let finished = expectation(description: "request finished")
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        session.totusDataTask(with: URLRequest(url: pageURL),
                              route: route,
                              userAgent: .tab(customUserAgent: UserAgent.desktopUserAgent()),
                              network: network) { _, _, error in
            XCTAssertNil(error)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 10)
        let requests = TotusRecordingURLProtocol.recorder.requests
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "User-Agent"), UserAgent.desktopUserAgent())
    }

    func testDataTask_withoutAUserAgent_sendsNothing() async {
        let (session, route) = recordingSession()
        let finished = expectation(description: "completion called")

        session.totusDataTask(with: URLRequest(url: pageURL),
                              route: route,
                              network: TotusNetwork()) { data, response, error in
            XCTAssertNil(data)
            XCTAssertNil(response)
            XCTAssertEqual(error as? TotusNetworkError, .userAgentUnavailable)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 10)
        XCTAssertTrue(TotusRecordingURLProtocol.recorder.requests.isEmpty)
    }

    func testDataTask_afterTheProxyChanged_sendsNothing() async {
        let routes = TotusProxyRoutes()
        routes.setConfigurations([], forProfile: nil)
        let (session, route) = recordingSession(routes: routes)
        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: nil)
        let finished = expectation(description: "completion called")
        let network = TotusNetwork(identity: StubIdentity(userAgent: webKitUserAgent()))

        session.totusDataTask(with: URLRequest(url: pageURL), route: route, network: network) { _, _, error in
            XCTAssertEqual(error as? TotusNetworkError, .proxyChanged)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 10)
        XCTAssertTrue(TotusRecordingURLProtocol.recorder.requests.isEmpty)
    }

    // MARK: - Helpers

    private let pageURL = URL(string: "https://example.com/")!

    private func createIdentity(cache: TotusUserAgentCache,
                                device: String = "iPhone",
                                reader: StubReader) -> TotusUserAgentIdentity {
        return TotusUserAgentIdentity(cache: cache, device: device, read: { await reader.next() })
    }

    /// A route for the default profile, which connects directly.
    private func directRoute() -> TotusRoute {
        let routes = TotusProxyRoutes()
        routes.setConfigurations([], forProfile: nil)
        return routes.configure(.ephemeral, forProfile: nil)
    }

    private func recordingSession(routes: TotusProxyRoutes? = nil) -> (URLSession, TotusRoute) {
        TotusRecordingURLProtocol.recorder.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TotusRecordingURLProtocol.self]
        let routes = routes ?? {
            let routes = TotusProxyRoutes()
            routes.setConfigurations([], forProfile: nil)
            return routes
        }()
        let route = routes.configure(configuration, forProfile: nil)
        return (URLSession(configuration: configuration), route)
    }

    private func createCache(systemBuild: String? = nil, applicationName: String? = nil) -> TotusUserAgentCache {
        return TotusUserAgentCache(defaults: defaults,
                                   systemBuild: systemBuild ?? self.systemBuild,
                                   applicationName: applicationName ?? self.applicationName)
    }

    private func webKitUserAgent() -> String {
        return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + applicationName
    }
}

/// Answers in turn with each of `answers`, then with nil, and counts how often it was asked.
private actor StubReader {
    private var answers: [String?]
    private let delay: TimeInterval
    private(set) var reads = 0

    init(answers: [String?], delay: TimeInterval = 0) {
        self.answers = answers
        self.delay = delay
    }

    func next() async -> String? {
        reads += 1
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        return answers.isEmpty ? nil : answers.removeFirst()
    }
}

private struct StubIdentity: TotusRequestIdentity {
    let userAgent: String
    var standard: String?

    func mobileUserAgent() async throws -> String {
        return userAgent
    }

    func standardUserAgent() async throws -> String {
        return standard ?? userAgent
    }
}

/// Answers every request with an empty 200 response, and records what was sent.
final class TotusRecordingURLProtocol: URLProtocol {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [URLRequest] = []

        var requests: [URLRequest] {
            lock.withLock { recorded }
        }

        func record(_ request: URLRequest) {
            lock.withLock { recorded.append(request) }
        }

        func reset() {
            lock.withLock { recorded = [] }
        }
    }

    static let recorder = Recorder()

    override class func canInit(with request: URLRequest) -> Bool {
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        Self.recorder.record(request)
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        if let response {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
