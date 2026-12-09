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

    // MARK: - Learner

    @MainActor
    func testLearner_storesWhatWebKitReports() {
        let cache = createCache()
        let completed = expectation(description: "completion")
        let userAgent = webKitUserAgent()

        TotusUserAgentLearner(cache: cache, device: "iPhone", read: { $0(userAgent) })
            .learnIfNeeded { completed.fulfill() }

        wait(for: [completed], timeout: 1)
        XCTAssertEqual(cache.mobile, userAgent)
    }

    @MainActor
    func testLearner_doesNotReadAgainWhenTheCacheIsCurrent() {
        let cache = createCache()
        cache.store(webKitUserAgent(), device: "iPhone")
        let completed = expectation(description: "completion")

        TotusUserAgentLearner(cache: cache, device: "iPhone", read: { _ in XCTFail("read WebKit again") })
            .learnIfNeeded { completed.fulfill() }

        wait(for: [completed], timeout: 1)
    }

    @MainActor
    func testLearner_keepsNothingWhenWebKitFails() {
        let cache = createCache()
        let completed = expectation(description: "completion")

        TotusUserAgentLearner(cache: cache, device: "iPhone", read: { $0(nil) })
            .learnIfNeeded { completed.fulfill() }

        wait(for: [completed], timeout: 1)
        XCTAssertNil(cache.mobile)
    }

    @MainActor
    func testLearner_readsMobileSafarisUserAgentFromWebKit() async throws {
        let cache = TotusUserAgentCache(defaults: defaults)
        let completed = expectation(description: "WebKit reports its User-Agent")

        TotusUserAgentLearner(cache: cache, device: UIDevice.current.model).learnIfNeeded { completed.fulfill() }

        // Starting a web content process took over 30 s once on a CI runner busy with the rest of the suite.
        await fulfillment(of: [completed], timeout: 120)
        let userAgent = try XCTUnwrap(cache.mobile, "WebKit's User-Agent did not end with the application name")
        XCTAssertTrue(userAgent.hasPrefix("Mozilla/5.0 (\(UIDevice.current.model); CPU "), userAgent)
        XCTAssertTrue(userAgent.hasSuffix(" like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                                          + TotusUserAgent.applicationName), userAgent)
    }

    // MARK: - Helpers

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
