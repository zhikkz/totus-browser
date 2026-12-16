// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Network
import Security
import Shared
@testable import SiteImageView
import Storage
import TabDataStore
import TestKit
import UIKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusProfileManagerTests: XCTestCase {
    private static let socks = TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080)
    private static let credential = TotusProxyCredential(username: "user", password: "secret")

    private var routes: TotusProxyRoutes!
    private var credentials: TotusMemoryProxyCredentialStore!
    private var store: TotusMemoryProfileStore!
    private var host: RecordingTabHost!
    private var notificationCenter: NotificationCenter!
    private var defaultStore: WKWebsiteDataStore!
    private var dataStores: TotusWebsiteDataStores!
    private var historyDatabases: TotusProfilePlaces!
    private var historyRoot: URL!
    private var siteImages: TotusSiteImageStores!
    private var siteImagesRoot: URL!
    private var requestCaches: TotusRequestCaches!
    private var removedStores: [UUID] = []
    private var websiteDataIDs: [UUID] = []
    private var protectedDataAvailable = true

    override func setUp() async throws {
        try await super.setUp()
        routes = TotusProxyRoutes()
        credentials = TotusMemoryProxyCredentialStore()
        store = TotusMemoryProfileStore()
        host = RecordingTabHost(routes: routes)
        notificationCenter = NotificationCenter()
        defaultStore = .nonPersistent()
        removedStores = []
        websiteDataIDs = []
        protectedDataAvailable = true
        dataStores = makeDataStores()
        historyDatabases = TotusProfilePlaces(notificationCenter: NotificationCenter())
        historyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("totus-\(UUID().uuidString)")
        siteImagesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("totus-\(UUID().uuidString)")
        siteImages = TotusSiteImageStores(directory: siteImagesRoot)
        requestCaches = TotusRequestCaches(directory: siteImagesRoot.appendingPathComponent("requests"))
    }

    override func tearDown() async throws {
        routes = nil
        credentials = nil
        store = nil
        host = nil
        notificationCenter = nil
        defaultStore = nil
        dataStores = nil
        historyDatabases.suspend()
        historyDatabases = nil
        try? FileManager.default.removeItem(at: historyRoot)
        historyRoot = nil
        siteImages = nil
        requestCaches = nil
        try? FileManager.default.removeItem(at: siteImagesRoot)
        siteImagesRoot = nil
        try await super.tearDown()
    }

    // MARK: - Routes

    func testConfigure_givesEachSessionCookiesNoOtherSessionSees() throws {
        routes.setConfigurations([], forProfile: nil)
        let first = URLSessionConfiguration.default
        let second = URLSessionConfiguration.default
        _ = routes.configure(first, forProfile: nil)
        _ = routes.configure(second, forProfile: nil)

        XCTAssertNil(first.urlCache)
        XCTAssertNil(first.urlCredentialStorage)
        let firstCookies = try XCTUnwrap(first.httpCookieStorage)
        let secondCookies = try XCTUnwrap(second.httpCookieStorage)
        XCTAssertFalse(firstCookies === HTTPCookieStorage.shared)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "totus-test", .value: "1", .domain: "example.com", .path: "/",
        ]))
        firstCookies.setCookie(cookie)
        XCTAssertEqual(firstCookies.cookies?.map(\.name), ["totus-test"])
        XCTAssertEqual(secondCookies.cookies ?? [], [])
        XCTAssertFalse(HTTPCookieStorage.shared.cookies?.contains(cookie) ?? false)
    }

    func testRoute_isOutOfDateOnceItsProfilesProxyChanges() {
        let work = UUID()
        let beforeStart = routes.configure(.ephemeral, forProfile: work)
        XCTAssertTrue(beforeStart.isCurrent)
        routes.setConfigurations([], forProfile: work)
        XCTAssertFalse(beforeStart.isCurrent)

        let defaultRoute = routes.configure(.ephemeral, forProfile: nil)
        let workRoute = routes.configure(.ephemeral, forProfile: work)
        XCTAssertEqual(workRoute.profileID, work)
        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: work)
        XCTAssertTrue(defaultRoute.isCurrent)
        XCTAssertFalse(workRoute.isCurrent)

        let beforeRemoval = routes.configure(.ephemeral, forProfile: work)
        XCTAssertTrue(beforeRemoval.isCurrent)
        routes.removeProfile(work)
        XCTAssertFalse(beforeRemoval.isCurrent)
    }

    func testRoute_ofTheDefaultProfile_isTheSameByItsIDOrNil() {
        let byID = routes.configure(.ephemeral, forProfile: TotusProxyRoutes.defaultProfileID)
        let byNil = routes.configure(.ephemeral, forProfile: nil)
        XCTAssertNil(byID.profileID)
        XCTAssertNil(byNil.profileID)
        routes.setConfigurations([], forProfile: nil)
        XCTAssertFalse(byID.isCurrent)
        XCTAssertFalse(byNil.isCurrent)
    }

    func testSlot_keepsASessionPerProfileUntilItsProxyChanges() {
        let work = UUID()
        routes.setConfigurations([], forProfile: nil)
        let slot = TotusSessionSlot(routes: routes, makeConfiguration: { .ephemeral })
        defer { slot.invalidate() }

        let defaultSession = slot.session(forProfile: nil)
        XCTAssertTrue(slot.session(forProfile: nil).session === defaultSession.session)
        XCTAssertTrue(slot.session().session === defaultSession.session)
        XCTAssertNil(defaultSession.session.configuration.urlCache)

        let unset = slot.session(forProfile: work)
        XCTAssertFalse(unset.session === defaultSession.session)
        XCTAssertEqual(unset.route.profileID, work)
        XCTAssertEqual(unset.session.configuration.proxyConfigurations.map(\.allowFailover), [false])

        routes.setConfigurations([], forProfile: work)
        let replaced = slot.session(forProfile: work)
        XCTAssertFalse(replaced.session === unset.session)
        XCTAssertTrue(replaced.route.isCurrent)
        XCTAssertTrue(replaced.session.configuration.proxyConfigurations.isEmpty)
        XCTAssertTrue(slot.session(forProfile: nil).session === defaultSession.session)

        routes.activeProfileID = work
        XCTAssertTrue(slot.session().session === replaced.session)
    }

    // MARK: - Website data stores

    func testStores_keepEachProfilesDataApart() {
        let work = UUID()
        let defaultNormal = dataStores.store(forProfile: nil, isPrivate: false)
        let defaultPrivate = dataStores.store(forProfile: nil, isPrivate: true)
        let workNormal = dataStores.store(forProfile: work, isPrivate: false)
        let workPrivate = dataStores.store(forProfile: work, isPrivate: true)

        XCTAssertTrue(defaultNormal === defaultStore)
        XCTAssertTrue(dataStores.store(forProfile: TotusProfile.defaultID, isPrivate: false) === defaultStore)
        XCTAssertEqual(Set([defaultNormal, defaultPrivate, workNormal, workPrivate].map { ObjectIdentifier($0) }).count, 4)
        XCTAssertTrue(dataStores.store(forProfile: work, isPrivate: false) === workNormal)
        XCTAssertTrue(dataStores.store(forProfile: work, isPrivate: true) === workPrivate)
        XCTAssertFalse(workPrivate.isPersistent)
        XCTAssertFalse(defaultPrivate.isPersistent)

        XCTAssertEqual(dataStores.profileID(of: workNormal), work)
        XCTAssertEqual(dataStores.profileID(of: workPrivate), work)
        XCTAssertEqual(dataStores.profileID(of: defaultNormal), TotusProfile.defaultID)
        XCTAssertEqual(dataStores.profileID(of: defaultPrivate), TotusProfile.defaultID)
        XCTAssertEqual(dataStores.profileID(of: .nonPersistent()), TotusProfile.unknownID)
    }

    func testStores_ofAProfileWithoutAProxy_cannotConnect() {
        let work = UUID()
        XCTAssertNil(dataStores.proxyConfigurations(forProfile: work))
        XCTAssertEqual(dataStores.store(forProfile: work, isPrivate: false).proxyConfigurations.map(\.allowFailover),
                       [false])
        XCTAssertEqual(dataStores.store(forProfile: work, isPrivate: true).proxyConfigurations.map(\.allowFailover),
                       [false])
        XCTAssertEqual(dataStores.store(forProfile: nil, isPrivate: false).proxyConfigurations.map(\.allowFailover),
                       [false])
    }

    func testSetProxy_reachesBothStoresOfTheProfile() {
        let work = UUID()
        dataStores.setProxyConfigurations([], forProfile: work, forcingSessionReset: false)
        let normal = dataStores.store(forProfile: work, isPrivate: false)
        let privateStore = dataStores.store(forProfile: work, isPrivate: true)
        let otherProfile = dataStores.store(forProfile: UUID(), isPrivate: false)
        XCTAssertTrue(normal.proxyConfigurations.isEmpty)
        XCTAssertTrue(privateStore.proxyConfigurations.isEmpty)

        dataStores.setProxyConfigurations([TotusProxyRoutes.unreachable], forProfile: work, forcingSessionReset: false)
        XCTAssertEqual(normal.proxyConfigurations.count, 1)
        XCTAssertEqual(privateStore.proxyConfigurations.count, 1)

        dataStores.setProxyConfigurations([TotusProxyRoutes.unreachable], forProfile: work, forcingSessionReset: true)
        XCTAssertEqual(normal.proxyConfigurations.count, 2, "The reset adds the configuration that drops old sessions")
        XCTAssertEqual(privateStore.proxyConfigurations.count, 2)
        XCTAssertEqual(dataStores.proxyConfigurations(forProfile: work)?.count, 1)
        XCTAssertEqual(otherProfile.proxyConfigurations.map(\.allowFailover), [false])
    }

    func testSetProxy_ofTheDefaultProfile_reachesItsStoreAtOnce() {
        dataStores.setProxyConfigurations([], forProfile: nil, forcingSessionReset: false)
        XCTAssertTrue(defaultStore.proxyConfigurations.isEmpty)
        dataStores.setProxyConfigurations([TotusProxyRoutes.unreachable], forProfile: nil, forcingSessionReset: false)
        XCTAssertEqual(defaultStore.proxyConfigurations.count, 1)
    }

    func testEndPrivateBrowsing_givesTheNextPrivateTabANewStoreWithTheProxy() {
        let work = UUID()
        dataStores.setProxyConfigurations([], forProfile: work, forcingSessionReset: false)
        let first = dataStores.store(forProfile: work, isPrivate: true)
        let normal = dataStores.store(forProfile: work, isPrivate: false)
        dataStores.endPrivateBrowsing()

        let second = dataStores.store(forProfile: work, isPrivate: true)
        XCTAssertFalse(first === second)
        XCTAssertTrue(second.proxyConfigurations.isEmpty)
        XCTAssertTrue(dataStores.store(forProfile: work, isPrivate: false) === normal)
        XCTAssertEqual(dataStores.profileID(of: first), TotusProfile.unknownID)
    }

    func testRemoveData_deletesTheProfilesStoreButNeverTheDefaultOne() async throws {
        let work = UUID()
        dataStores.setProxyConfigurations([], forProfile: work, forcingSessionReset: false)
        let normal = dataStores.store(forProfile: work, isPrivate: false)

        try await dataStores.removeData(forProfile: TotusProfile.defaultID)
        XCTAssertEqual(removedStores, [])
        try await dataStores.removeData(forProfile: work)
        XCTAssertEqual(removedStores, [work])
        XCTAssertNil(dataStores.proxyConfigurations(forProfile: work))
        XCTAssertEqual(dataStores.profileID(of: normal), TotusProfile.unknownID)
        XCTAssertTrue(dataStores.store(forProfile: nil, isPrivate: false) === defaultStore)
    }

    // MARK: - Manager

    func testStart_setsEveryProfilesProxy() {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        let home = TotusProfile(name: "Home", color: .green)
        store.list = TotusProfileList(profiles: [work, home])
        let manager = makeManager()

        manager.start(store: store)

        XCTAssertEqual(manager.profiles.map(\.id), [TotusProfile.defaultID, work.id, home.id])
        XCTAssertTrue(routes.configurations(forProfile: nil).isEmpty)
        XCTAssertEqual(routes.configurations(forProfile: work.id).map(\.allowFailover), [false])
        XCTAssertTrue(routes.configurations(forProfile: home.id).isEmpty)
        XCTAssertEqual(dataStores.proxyConfigurations(forProfile: work.id)?.count, 1)
        XCTAssertTrue(defaultStore.proxyConfigurations.isEmpty)
        XCTAssertEqual(host.events, [])
    }

    func testDidSelectTab_setsTheWindowsCurrentProfile() {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let window = WindowUUID()
        let otherWindow = WindowUUID()
        XCTAssertNil(manager.currentProfileID(in: window))

        manager.didSelectTab(ofProfile: work.id, in: window)
        XCTAssertEqual(manager.currentProfileID(in: window), work.id)
        XCTAssertNil(manager.currentProfileID(in: otherWindow))
        XCTAssertEqual(routes.activeProfileID, work.id)

        manager.didSelectTab(ofProfile: nil, in: otherWindow)
        XCTAssertNil(routes.activeProfileID)
        XCTAssertEqual(manager.currentProfileID(in: window), work.id)

        manager.didSelectTab(ofProfile: TotusProfile.defaultID, in: window)
        XCTAssertNil(manager.currentProfileID(in: window))
        manager.didSelectTab(ofProfile: UUID(), in: window)
        XCTAssertNil(manager.currentProfileID(in: window), "A tab of a deleted profile opens tabs in the default one")

        manager.didSelectTab(ofProfile: work.id, in: window)
        XCTAssertEqual(routes.profileID(inWindow: window), work.id)
        XCTAssertNil(routes.profileID(inWindow: otherWindow))
        manager.windowDidBecomeActive(otherWindow)
        XCTAssertNil(routes.activeProfileID)
        XCTAssertEqual(manager.activeWindow, otherWindow)
        manager.windowDidClose(window)
        XCTAssertNil(manager.currentProfileID(in: window))
        XCTAssertNil(routes.profileID(inWindow: window), "A closed window falls back to the active profile")
        XCTAssertEqual(manager.activeWindow, otherWindow)
        manager.windowDidClose(otherWindow)
        XCTAssertNil(manager.activeWindow)
    }

    func testDidSelectTab_ofAnotherProfile_makesTheHomepageFetchItsBookmarksAndTopSites() {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let window = WindowUUID()
        let refreshes = HomepageRefreshRecorder(notificationCenter: notificationCenter)

        manager.didSelectTab(ofProfile: nil, in: window)
        XCTAssertEqual(refreshes.names, [], "A window starts in the default profile")
        manager.didSelectTab(ofProfile: work.id, in: window)
        XCTAssertEqual(refreshes.names, [.BookmarksUpdated, .TopSitesUpdated])
        manager.didSelectTab(ofProfile: work.id, in: window)
        XCTAssertEqual(refreshes.names.count, 2, "Another tab of the same profile changes nothing")
        manager.didSelectTab(ofProfile: TotusProfile.defaultID, in: window)
        XCTAssertEqual(refreshes.names.count, 4)
    }

    func testSave_whetherAProfileSharesBookmarks_makesTheHomepageFetchThemAgain() async throws {
        var work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let refreshes = HomepageRefreshRecorder(notificationCenter: notificationCenter)

        work.name = "Office"
        try await manager.save(work)
        XCTAssertEqual(refreshes.names, [])

        work.sharesBookmarks.toggle()
        try await manager.save(work)
        XCTAssertEqual(refreshes.names, [.BookmarksUpdated, .TopSitesUpdated])
    }

    func testRemove_theWindowsProfile_makesTheHomepageFetchTheDefaultProfilesBookmarks() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
        let home = TotusProfile(name: "Home", color: .green)
        store.list = TotusProfileList(profiles: [work, home])
        let manager = makeManager()
        manager.start(store: store)
        manager.didSelectTab(ofProfile: work.id, in: WindowUUID())
        let refreshes = HomepageRefreshRecorder(notificationCenter: notificationCenter)

        try await manager.remove(home.id)
        XCTAssertEqual(refreshes.names, [], "No window was in the removed profile")

        try await manager.remove(work.id)
        XCTAssertEqual(refreshes.names, [.BookmarksUpdated, .TopSitesUpdated])
    }

    func testImageScope_isTheWindowsCurrentProfile() {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let window = WindowUUID()

        XCTAssertEqual(manager.imageScope(in: window), SiteImageScope(profileID: nil, isPrivate: false))
        manager.didSelectTab(ofProfile: work.id, in: window)

        XCTAssertEqual(manager.imageScope(in: window), SiteImageScope(profileID: work.id, isPrivate: false))
        XCTAssertEqual(manager.imageScope(in: window, isPrivate: true), SiteImageScope(profileID: work.id, isPrivate: true))
        XCTAssertEqual(manager.imageScope(in: WindowUUID()), SiteImageScope(profileID: nil, isPrivate: false))
    }

    func testSave_aNewProfile_setsItsProxyWithoutClosingWebViews() async throws {
        let manager = makeManager()
        manager.start(store: store)
        let changed = expectation(forNotification: TotusProfileManager.didChangeNotification,
                                  object: manager,
                                  notificationCenter: notificationCenter)
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)

        try await manager.save(work)

        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(manager.profiles.map(\.id), [TotusProfile.defaultID, work.id])
        XCTAssertEqual(store.list.profiles.map(\.id), [TotusProfile.defaultID, work.id])
        XCTAssertEqual(routes.configurations(forProfile: work.id).count, 1)
        XCTAssertEqual(dataStores.proxyConfigurations(forProfile: work.id)?.count, 1)
        XCTAssertEqual(host.events, [])
    }

    func testSave_aNewProxy_closesTheProfilesWebViewsBeforeItIsSet() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let workStore = dataStores.store(forProfile: work.id, isPrivate: false)
        var proxied = work
        proxied.proxy = Self.socks

        try await manager.save(proxied)

        XCTAssertEqual(host.events, [.tearDown(work.id, proxies: 0), .restore(work.id, proxies: 1)])
        XCTAssertEqual(workStore.proxyConfigurations.count, 2, "The old connections are dropped")
        XCTAssertEqual(store.list.profile(withID: work.id)?.proxy, Self.socks)
    }

    func testReloadWebViews_ofSomeProfiles_closesThemAroundTheChange() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
        let home = TotusProfile(name: "Home", color: .green)
        store.list = TotusProfileList(profiles: [work, home])
        let manager = makeManager()
        manager.start(store: store)
        var eventsAtChange: [RecordingTabHost.Event] = []

        await manager.reloadWebViews(ofProfiles: [work.id, TotusProfile.defaultID, UUID()]) {
            eventsAtChange = host.events
        }

        let tornDown: [RecordingTabHost.Event] = [.tearDown(nil, proxies: 0), .tearDown(work.id, proxies: 0)]
        XCTAssertEqual(eventsAtChange, tornDown)
        XCTAssertEqual(host.events, tornDown + [.restore(nil, proxies: 0), .restore(work.id, proxies: 0)])
    }

    func testSave_withoutAProxyChange_keepsTheWebViews() async throws {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: work.id)
        var renamed = work
        renamed.name = "Office"
        renamed.color = .red

        try await manager.save(renamed)

        XCTAssertEqual(host.events, [])
        XCTAssertTrue(route.isCurrent)
        XCTAssertEqual(manager.profiles.last?.name, "Office")
        XCTAssertEqual(store.list.profiles.last?.color, .red)
    }

    func testSave_aFraudWarningChange_reloadsTheProfilesWebViewsButKeepsItsProxy() async throws {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: work.id)
        var changed = work
        changed.warnsOfFraudulentWebsites = false

        try await manager.save(changed)

        XCTAssertEqual(host.events, [.tearDown(work.id, proxies: 1), .restore(work.id, proxies: 1)])
        XCTAssertTrue(route.isCurrent, "The proxy and its connections stay")
        XCTAssertFalse(manager.warnsOfFraudulentWebsites(inProfile: work.id))
        XCTAssertTrue(manager.warnsOfFraudulentWebsites(inProfile: nil))
        XCTAssertTrue(manager.warnsOfFraudulentWebsites(inProfile: UUID()), "A profile not in the list warns")
    }

    func testSave_aWebRTCChange_reloadsTheProfilesWebViewsButKeepsItsConnections() async throws {
        let home = TotusProfile(name: "Home", color: .blue)
        store.list = TotusProfileList(profiles: [home])
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: home.id)
        XCTAssertTrue(manager.pagePolicy(inProfile: home.id).allowsWebRTC)
        var changed = home
        changed.webRTC = .off

        try await manager.save(changed)

        XCTAssertEqual(host.events,
                       [.tearDown(home.id, proxies: 0), .restore(home.id, proxies: 0)],
                       "A profile without a proxy connects directly before and after")
        XCTAssertTrue(route.isCurrent, "Its connections stay")
        XCTAssertFalse(manager.pagePolicy(inProfile: home.id).allowsWebRTC)
    }

    func testSave_aWebRTCModeWhileAProxyIsSet_keepsTheWebViewsAndWebRTCOff() async throws {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks, webRTC: .off)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        _ = routes.configure(.ephemeral, forProfile: work.id)
        var changed = work
        changed.webRTC = .allowed

        try await manager.save(changed)

        XCTAssertEqual(host.events, [], "With a proxy, WebRTC stays off")
        XCTAssertFalse(manager.pagePolicy(inProfile: work.id).allowsWebRTC)
        XCTAssertEqual(manager.list.profile(withID: work.id)?.webRTC, .allowed, "The setting is kept for later")
    }

    func testPagePolicy_followsTheProfile() {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks, warnsOfFraudulentWebsites: false)
        let calls = TotusProfile(name: "Calls", color: .green, proxy: Self.socks, webRTC: .allowed)
        let quiet = TotusProfile(name: "Quiet", color: .red, webRTC: .off)
        store.list = TotusProfileList(profiles: [work, calls, quiet])
        let manager = makeManager()
        manager.start(store: store)

        XCTAssertEqual(manager.pagePolicy(inProfile: nil),
                       TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: true, usesProxy: false))
        XCTAssertEqual(manager.pagePolicy(inProfile: work.id),
                       TotusPagePolicy(warnsOfFraudulentWebsites: false, allowsWebRTC: false, usesProxy: true))
        XCTAssertEqual(manager.pagePolicy(inProfile: calls.id),
                       TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: false, usesProxy: true),
                       "A proxy turns WebRTC off whatever the profile's setting")
        XCTAssertEqual(manager.pagePolicy(inProfile: quiet.id),
                       TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: false, usesProxy: false))
        XCTAssertEqual(manager.pagePolicy(inProfile: UUID()), .unknownProfile)
    }

    func testSave_aPassword_keepsItInTheKeychainOnly() async throws {
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)

        try await manager.save(work, credential: .set(Self.credential))

        XCTAssertEqual(credentials.credentials[work.id], Self.credential)
        XCTAssertEqual(manager.profiles.last?.proxy?.hasCredential, true)
        XCTAssertEqual(store.list.profile(withID: work.id)?.proxy?.hasCredential, true)
        XCTAssertEqual(host.events, [.tearDown(work.id, proxies: 1), .restore(work.id, proxies: 1)])
        let json = String(decoding: try JSONEncoder.totusProfiles.encode(store.list), as: UTF8.self)
        XCTAssertFalse(json.contains(Self.credential.password))
        XCTAssertFalse(json.contains(Self.credential.username))

        try await manager.save(work, credential: .remove)
        XCTAssertNil(credentials.credentials[work.id])
        XCTAssertEqual(store.list.profile(withID: work.id)?.proxy?.hasCredential, false)
    }

    func testSave_removingTheProxy_deletesItsPassword() async throws {
        var proxy = Self.socks
        proxy.hasCredential = true
        let work = TotusProfile(name: "Work", color: .blue, proxy: proxy)
        credentials.credentials[work.id] = Self.credential
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        var direct = work
        direct.proxy = nil

        try await manager.save(direct)

        XCTAssertNil(credentials.credentials[work.id])
        XCTAssertTrue(routes.configurations(forProfile: work.id).isEmpty)
        XCTAssertEqual(host.events, [.tearDown(work.id, proxies: 1), .restore(work.id, proxies: 0)])
    }

    func testSave_whenTheListCannotBeSaved_changesNothing() async {
        let manager = makeManager()
        manager.start(store: store)
        store.failsToSave = true
        let work = TotusProfile(name: "Work", color: .blue)

        do {
            try await manager.save(work)
            XCTFail("Saving should fail")
        } catch {}

        XCTAssertEqual(manager.profiles.map(\.id), [TotusProfile.defaultID])
        XCTAssertEqual(routes.configurations(forProfile: work.id).map(\.allowFailover), [false])
    }

    func testSave_whenTheListCannotBeSaved_restoresEachCredentialChange() async throws {
        var home = TotusProfile.makeDefault()
        home.proxy = Self.socks
        home.proxy?.hasCredential = true
        var direct = home
        direct.proxy = nil
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        let next = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        let original = TotusProfileList(profiles: [home])
        store.list = original
        credentials.credentials[home.id] = Self.credential
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: nil)
        let changed = expectation(forNotification: TotusProfileManager.didChangeNotification,
                                  object: manager,
                                  notificationCenter: notificationCenter)
        changed.isInverted = true
        store.failsToSave = true
        let edits: [(TotusProfile, TotusProxyCredentialChange)] = [
            (work, .set(next)), (home, .set(next)), (home, .remove), (direct, .keep), (direct, .remove),
        ]
        for (profile, change) in edits {
            do {
                try await manager.save(profile, credential: change)
                XCTFail("Saving should fail")
            } catch CocoaError.fileWriteUnknown {}
            XCTAssertEqual(manager.list, original)
            XCTAssertEqual(store.list, original)
            XCTAssertTrue(credentials.credentials == [home.id: Self.credential])
            XCTAssertTrue(credentials.undo == nil)
            XCTAssertTrue(route.isCurrent)
            XCTAssertEqual(defaultStore.proxyConfigurations.map(\.allowFailover), [false])
            XCTAssertNil(dataStores.proxyConfigurations(forProfile: work.id))
            XCTAssertEqual(host.events, [])
        }
        await fulfillment(of: [changed], timeout: 0.1)
        let restarted = makeManager()
        restarted.start(store: store)
        XCTAssertTrue(restarted.credential(forProfile: home.id) == Self.credential)
    }

    func testSave_keychainFailuresDoNotPublishTheEdit() async throws {
        var home = TotusProfile.makeDefault()
        home.proxy = Self.socks
        home.proxy?.hasCredential = true
        store.list = TotusProfileList(profiles: [home])
        credentials.credentials[home.id] = Self.credential
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: nil)
        var direct = home
        direct.proxy = nil
        credentials.failingWrites = [1]
        for (read, record) in [(true, false), (false, true), (false, false)] {
            credentials.failsToRead = read
            credentials.failsToRecordUndo = record
            do {
                try await manager.save(direct)
                XCTFail("The proxy must stay enabled")
            } catch TotusProxyCredentialError.keychain {
                XCTAssertEqual(credentials.writes, read || record ? 0 : 1)
            }
            XCTAssertTrue(credentials.credentials[home.id] == Self.credential)
            XCTAssertTrue(credentials.undo == nil)
            XCTAssertEqual(store.list.defaultProfile, home)
            XCTAssertEqual(manager.list, store.list)
            XCTAssertTrue(route.isCurrent)
            XCTAssertEqual(host.events, [])
        }
    }

    func testSave_failedRollbackBlocksUntilRestartCanRecover() async throws {
        var home = TotusProfile.makeDefault()
        home.proxy = Self.socks
        home.proxy?.hasCredential = true
        store.list = TotusProfileList(profiles: [home])
        credentials.credentials[home.id] = Self.credential
        let manager = makeManager()
        manager.start(store: store)
        store.failsToSave = true
        credentials.failingWrites = [2, 3, 4]
        let next = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        do {
            try await manager.save(home, credential: .set(next))
            XCTFail("Both the list write and the rollback should fail")
        } catch TotusProxyCredentialError.recoveryRequired {}
        XCTAssertTrue(credentials.undo?.previous == Self.credential)
        XCTAssertTrue(credentials.credentials[home.id] == next)
        XCTAssertTrue(manager.credential(forProfile: home.id) == nil)
        XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
        store.failsToSave = false
        let restarted = makeManager()
        restarted.start(store: store)
        XCTAssertTrue(restarted.credential(forProfile: home.id) == nil)
        XCTAssertEqual(defaultStore.proxyConfigurations.map(\.allowFailover), [false])
        do {
            try await restarted.save(.makeDefault())
            XCTFail("A pending rollback must not be overwritten")
        } catch TotusProfileError.unavailable {}
        XCTAssertTrue(credentials.undo?.previous == Self.credential)
        await restarted.reloadCredentials()
        XCTAssertTrue(restarted.credential(forProfile: home.id) == Self.credential)
        XCTAssertTrue(credentials.undo == nil)
        XCTAssertEqual(store.list.defaultProfile, home)
        XCTAssertEqual(credentials.writes, 5, "The edit tried the rollback again before giving up")
    }

    func testSave_errorAfterReplacementKeepsTheCommittedPair() async throws {
        let manager = makeManager()
        manager.start(store: store)
        store.failsAfterSave = true
        var home = TotusProfile.makeDefault()
        home.proxy = Self.socks
        try await manager.save(home, credential: .set(Self.credential))
        XCTAssertEqual(manager.list, store.list)
        XCTAssertTrue(credentials.undo == nil)
        let restarted = makeManager()
        restarted.start(store: store)
        XCTAssertTrue(restarted.credential(forProfile: home.id) == Self.credential)
        XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
    }

    func testStart_interruptedFirstCredentialWriteDoesNotLeaveAnOrphan() {
        let id = UUID()
        credentials.undo = TotusCredentialUndo(transactionID: UUID(), profileID: id, previous: nil)
        credentials.credentials[id] = Self.credential
        let manager = makeManager()
        manager.start(store: store)
        XCTAssertTrue(credentials.credentials.isEmpty)
        XCTAssertTrue(credentials.undo == nil)
        XCTAssertEqual(routes.configurations(forProfile: id).map(\.allowFailover), [false])
        XCTAssertTrue(routes.activeConfigurations.isEmpty)
    }

    func testStart_corruptFileNeverBecomesAFreshInstall() async throws {
        let file = TotusProfileFileStore(directory: historyRoot)
        try FileManager.default.createDirectory(at: historyRoot, withIntermediateDirectories: true)
        let broken = Data("{".utf8)
        try broken.write(to: file.fileURL)
        for _ in 0..<2 {
            let manager = makeManager()
            manager.start(store: file)
            XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
            XCTAssertEqual(defaultStore.proxyConfigurations.map(\.allowFailover), [false])
            do {
                try await manager.save(.makeDefault())
                XCTFail("An edit must not replace the corrupt file")
            } catch TotusProfileError.unavailable {}
            XCTAssertTrue(try Data(contentsOf: file.fileURL) == broken)
        }
    }

    func testStart_unreadableListBlocksBothStacksAndEditsUntilUnlock() async throws {
        var home = TotusProfile.makeDefault()
        home.proxy = Self.socks
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [home, work])
        store.failsToLoad = true
        let manager = makeManager()
        let privateStore = dataStores.store(forProfile: nil, isPrivate: true)
        manager.start(store: store)
        await manager.reloadCredentials()
        XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
        XCTAssertEqual(routes.configurations(forProfile: work.id).map(\.allowFailover), [false])
        XCTAssertEqual(defaultStore.proxyConfigurations.map(\.allowFailover), [false])
        XCTAssertEqual(privateStore.proxyConfigurations.map(\.allowFailover), [false])
        do {
            try await manager.save(.makeDefault())
            XCTFail("Do not overwrite the unreadable list")
        } catch TotusProfileError.unavailable {}
        do {
            try await manager.remove(work.id)
            XCTFail("Do not edit the unreadable list")
        } catch TotusProfileError.unavailable {}
        XCTAssertEqual(store.list.defaultProfile, home)
        XCTAssertTrue(host.events.isEmpty)
        store.failsToLoad = false
        await manager.reloadCredentials()
        XCTAssertEqual(manager.list, store.list)
        XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
        XCTAssertTrue(routes.configurations(forProfile: work.id).isEmpty)
        XCTAssertEqual(host.events, [.tearDown(nil, proxies: 1), .restore(nil, proxies: 1),
                                     .tearDown(work.id, proxies: 1), .restore(work.id, proxies: 0)])
    }

    func testListState_saysWhyTheListCannotBeRead() {
        store.loadError = TotusProfileListError.newerVersion(TotusProfileList.currentVersion + 1)
        let newer = makeManager()
        newer.start(store: store)
        XCTAssertEqual(newer.listState, .newerVersion)

        store.loadError = CocoaError(.fileReadCorruptFile)
        let damaged = makeManager()
        damaged.start(store: store)
        XCTAssertEqual(damaged.listState, .damaged)

        protectedDataAvailable = false
        let locked = makeManager()
        locked.start(store: store)
        XCTAssertEqual(locked.listState, .waitingForUnlock)
        XCTAssertEqual(routes.activeConfigurations.map(\.allowFailover), [false])
    }

    func testRetryLoading_onceTheListCanBeRead_bringsBackThePagesAndTheWindowsProfile() async {
        let work = TotusProfile(name: "Work", color: .blue)
        let window = WindowUUID()
        store.list = TotusProfileList(profiles: [work])
        store.failsToLoad = true
        let manager = makeManager()
        manager.start(store: store)
        manager.didSelectTab(ofProfile: UUID(), in: window)
        let blocked = await manager.retryLoading()
        XCTAssertFalse(blocked)
        XCTAssertEqual(manager.listState, .damaged)
        XCTAssertTrue(host.events.isEmpty)

        let homepage = HomepageRefreshRecorder(notificationCenter: notificationCenter)
        store.failsToLoad = false
        let recovered = await manager.retryLoading()
        XCTAssertTrue(recovered)
        XCTAssertEqual(manager.listState, .ready)
        XCTAssertEqual(manager.list, store.list)
        XCTAssertNil(manager.currentProfileID(in: window), "A profile the list does not name is no window's")
        XCTAssertEqual(homepage.names, [.BookmarksUpdated, .TopSitesUpdated])
        XCTAssertEqual(host.events, [.tearDown(nil, proxies: 1), .restore(nil, proxies: 0),
                                     .tearDown(work.id, proxies: 1), .restore(work.id, proxies: 0)])
    }

    func testForeground_readsTheListAgain() async {
        store.failsToLoad = true
        let manager = makeManager()
        manager.start(store: store)
        let ready = expectation(description: "The list is read when the app comes to the foreground")
        let observer = notificationCenter.addObserver(forName: TotusProfileManager.listStateDidChangeNotification,
                                                      object: nil,
                                                      queue: .main) { _ in ready.fulfill() }
        store.failsToLoad = false
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await fulfillment(of: [ready], timeout: 2)
        notificationCenter.removeObserver(observer)
        XCTAssertEqual(manager.listState, .ready)
    }

    func testResetProfiles_leavesTheDefaultProfileWithoutAProxyAndDeletesEveryOtherProfilesData() async throws {
        let withDatabases = UUID()
        let withWebsiteData = UUID()
        let withTabs = UUID()
        store.loadError = CocoaError(.fileReadCorruptFile)
        store.dataProfileIDs = [withDatabases]
        websiteDataIDs = [withWebsiteData, TotusProfile.defaultID]
        host.tabProfileIDs = [withTabs]
        credentials.credentials[withDatabases] = Self.credential
        credentials.credentials[TotusProfile.defaultID] = Self.credential
        credentials.undo = TotusCredentialUndo(transactionID: UUID(), profileID: withDatabases, previous: nil)
        let manager = makeManager()
        manager.start(store: store)
        XCTAssertEqual(manager.listState, .damaged)

        try await manager.resetProfiles()

        XCTAssertEqual(manager.listState, .ready)
        XCTAssertEqual(manager.list, .initial)
        XCTAssertEqual(store.list, .initial)
        XCTAssertEqual(store.listsMovedAside, 1)
        let removedTabs = host.events.filter { if case .remove = $0 { true } else { false } }
        XCTAssertEqual(Set(removedTabs), [.remove(withDatabases), .remove(withWebsiteData), .remove(withTabs)])
        // Every other profile is gone before the default profile may connect directly.
        XCTAssertEqual(store.removedDataBeforeLastSave, 3)
        XCTAssertEqual(Set(store.removedData), [withDatabases, withWebsiteData, withTabs])
        XCTAssertEqual(Set(removedStores), [withDatabases, withWebsiteData, withTabs])
        XCTAssertTrue(credentials.credentials.isEmpty)
        XCTAssertTrue(credentials.undo == nil)
        XCTAssertTrue(routes.activeConfigurations.isEmpty, "The default profile connects directly")
    }

    func testResetProfiles_isOnlyForADamagedList() async {
        let other = UUID()
        store.loadError = TotusProfileListError.newerVersion(TotusProfileList.currentVersion + 1)
        store.dataProfileIDs = [other]
        let manager = makeManager()
        manager.start(store: store)
        do {
            try await manager.resetProfiles()
            XCTFail("Only the newer version can read its list")
        } catch TotusProfileError.unavailable {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        XCTAssertEqual(store.listsMovedAside, 0)
        XCTAssertTrue(store.removedData.isEmpty)
        XCTAssertEqual(manager.listState, .newerVersion)
    }

    func testCredential_isReadOnlyForAProfileWhoseProxyHasOne() {
        var proxy = Self.socks
        proxy.hasCredential = true
        let work = TotusProfile(name: "Work", color: .blue, proxy: proxy)
        let direct = TotusProfile(name: "Home", color: .green)
        credentials.credentials[work.id] = Self.credential
        credentials.credentials[direct.id] = Self.credential
        store.list = TotusProfileList(profiles: [work, direct])
        let manager = makeManager()
        manager.start(store: store)

        XCTAssertEqual(manager.credential(forProfile: work.id), Self.credential)
        XCTAssertNil(manager.credential(forProfile: direct.id))
        XCTAssertNil(manager.credential(forProfile: UUID()))
        credentials.failsToRead = true
        XCTAssertNil(manager.credential(forProfile: work.id))
    }

    func testDuplicate_addsAProfileWithTheProxyAndPasswordButNoneOfTheData() async throws {
        var proxy = Self.socks
        proxy.hasCredential = true
        let work = TotusProfile(name: "Work", color: .red, note: "n", proxy: proxy)
        credentials.credentials[work.id] = Self.credential
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)

        let duplicated = try await manager.duplicate(work.id, named: "Work 2")
        let copy = try XCTUnwrap(duplicated)

        XCTAssertNotEqual(copy.id, work.id)
        XCTAssertEqual(copy.name, "Work 2")
        XCTAssertEqual(copy.proxy, proxy)
        XCTAssertEqual(credentials.credentials[copy.id], Self.credential)
        XCTAssertEqual(store.list.profiles.map(\.id), [TotusProfile.defaultID, work.id, copy.id])
        XCTAssertEqual(routes.configurations(forProfile: copy.id).count, 1)
        XCTAssertFalse(dataStores.store(forProfile: copy.id, isPrivate: false)
            === dataStores.store(forProfile: work.id, isPrivate: false))
        XCTAssertEqual(host.events, [], "The original profile's web views stay")
        let missing = try await manager.duplicate(UUID(), named: "None")
        XCTAssertNil(missing)
    }

    func testRemove_closesTheTabsBeforeDeletingTheProfilesData() async throws {
        var proxy = Self.socks
        proxy.hasCredential = true
        let work = TotusProfile(name: "Work", color: .blue, proxy: proxy)
        credentials.credentials[work.id] = Self.credential
        store.list = TotusProfileList(profiles: [work])
        let closedTabs = ClosedTabsStore(prefs: MockProfilePrefs())
        closedTabs.addTab(URL(string: "https://work.example")!, title: "Work", lastExecutedTime: 1, profileID: work.id)
        closedTabs.addTab(URL(string: "https://home.example")!, title: "Home", lastExecutedTime: 1, profileID: nil)
        let manager = makeManager()
        manager.start(store: store, closedTabs: closedTabs)
        let window = WindowUUID()
        manager.didSelectTab(ofProfile: work.id, in: window)
        _ = dataStores.store(forProfile: work.id, isPrivate: false)
        let history = historyDatabases.places(forProfile: work.id, rootPath: historyRoot.path)
        XCTAssertTrue(history.isOpen)
        let workImages = siteImages.stores(for: SiteImageScope(profileID: work.id, isPrivate: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: siteImages.profileDirectory(work.id).path))
        let workRequests = try XCTUnwrap(requestCaches.cache(forProfile: work.id, isPrivate: false))
        try FileManager.default.createDirectory(at: requestCaches.profileDirectory(work.id),
                                                withIntermediateDirectories: true)
        var stateWhenTabsClosed: (current: UUID?, removedStores: [UUID])?
        host.onEvent = { [unowned self] _ in
            stateWhenTabsClosed = (manager.currentProfileID(in: window), self.removedStores)
        }

        try await manager.remove(work.id)

        XCTAssertEqual(host.events, [.remove(work.id)])
        XCTAssertNil(stateWhenTabsClosed?.current, "Tabs opened meanwhile go to the default profile")
        XCTAssertEqual(stateWhenTabsClosed?.removedStores, [])
        XCTAssertEqual(manager.profiles.map(\.id), [TotusProfile.defaultID])
        XCTAssertEqual(store.list.profiles.map(\.id), [TotusProfile.defaultID])
        XCTAssertNil(routes.activeProfileID)
        XCTAssertEqual(routes.configurations(forProfile: work.id).map(\.allowFailover), [false])
        XCTAssertNil(credentials.credentials[work.id])
        XCTAssertEqual(removedStores, [work.id])
        XCTAssertEqual(store.removedData, [work.id])
        XCTAssertFalse(history.isOpen, "The history database is closed before its directory is deleted")
        XCTAssertFalse(historyDatabases.places(forProfile: work.id, rootPath: historyRoot.path).isOpen)
        XCTAssertEqual(closedTabs.tabs.map { $0.url.host }, ["home.example"], "Its recently closed tabs go with it")
        XCTAssertTrue(workImages.cleared.isSet)
        XCTAssertFalse(FileManager.default.fileExists(atPath: siteImages.profileDirectory(work.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: requestCaches.profileDirectory(work.id).path))
        XCTAssertFalse(requestCaches.cache(forProfile: work.id, isPrivate: false) === workRequests)
    }

    func testRemove_theDefaultProfile_fails() async {
        let manager = makeManager()
        manager.start(store: store)

        do {
            try await manager.remove(TotusProfile.defaultID)
            XCTFail("The default profile cannot be removed")
        } catch {
            XCTAssertEqual(error as? TotusProfileError, .cannotRemoveDefault)
        }
        try? await manager.remove(UUID())
        XCTAssertEqual(host.events, [])
        XCTAssertEqual(store.removedData, [])
    }

    func testProtectedData_setsTheProxiesWhosePasswordWasUnreadable() async {
        var proxy = Self.socks
        proxy.hasCredential = true
        let locked = TotusProfile(name: "Work", color: .blue, proxy: proxy)
        let direct = TotusProfile(name: "Home", color: .green)
        credentials.credentials[locked.id] = Self.credential
        credentials.failsToRead = true
        store.list = TotusProfileList(profiles: [locked, direct])
        let manager = makeManager()
        manager.start(store: store)
        XCTAssertEqual(routes.configurations(forProfile: locked.id).map(\.allowFailover), [false])
        let restored = expectation(description: "The selected tab comes back with the proxy")
        host.onEvent = { event in
            if case .restore = event { restored.fulfill() }
        }

        credentials.failsToRead = false
        notificationCenter.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await fulfillment(of: [restored], timeout: 2)

        XCTAssertEqual(host.events, [.tearDown(locked.id, proxies: 1), .restore(locked.id, proxies: 1)])
        await manager.reloadCredentials()
        XCTAssertEqual(host.events.count, 2, "Readable passwords are not set again")
    }

    // MARK: - Tabs

    func testTabData_savedWithoutAProfile_belongsToTheDefaultProfile() throws {
        let data = try JSONEncoder().encode(makeTabData(profileID: nil))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["profileID"], "Tabs of the default profile are saved as before profiles existed")
        XCTAssertNil(try JSONDecoder().decode(TabData.self, from: data).profileID)
    }

    func testTabData_keepsItsProfile() throws {
        let work = UUID()
        let data = try JSONEncoder().encode(makeTabData(profileID: work))
        XCTAssertEqual(try JSONDecoder().decode(TabData.self, from: data).profileID, work)
    }

    func testTabConfiguration_usesTheStoreOfTheTabsProfile() {
        let profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        let provider = TabConfigurationProvider(profile: profile, tabManager: MockTabManager())
        defer {
            TotusWebsiteDataStores.shared.endPrivateBrowsing()
            DependencyHelperMock().reset()
        }
        let work = UUID()
        let privateTab = Tab(profile: profile, isPrivate: true, windowUUID: .XCTestDefaultUUID)
        privateTab.profileID = work

        let privateStore = provider.configuration(for: privateTab).webViewConfiguration.websiteDataStore
        XCTAssertTrue(privateStore === TotusWebsiteDataStores.shared.store(forProfile: work, isPrivate: true))
        XCTAssertFalse(privateStore === TotusWebsiteDataStores.shared.store(forProfile: nil, isPrivate: true))
        XCTAssertFalse(privateStore.isPersistent)

        let defaultTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        let defaultTabStore = provider.configuration(for: defaultTab).webViewConfiguration.websiteDataStore
        XCTAssertTrue(defaultTabStore === WKWebsiteDataStore.default())
    }

    func testTabConfiguration_usesTheFraudWarningOfTheTabsProfile() {
        let profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        defer { DependencyHelperMock().reset() }
        let work = TotusProfile(name: "Work", color: .blue, warnsOfFraudulentWebsites: false)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let provider = TabConfigurationProvider(profile: profile, tabManager: MockTabManager())
        let workTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        workTab.profileID = work.id
        let defaultTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)

        let preferences = TotusWebPreferences(logger: MockLogger())

        let workPreferences = provider.configuration(for: workTab, profiles: manager, preferences: preferences)
            .webViewConfiguration.preferences
        XCTAssertFalse(workPreferences.isFraudulentWebsiteWarningEnabled)
        let defaultPreferences = provider.configuration(for: defaultTab, profiles: manager, preferences: preferences)
            .webViewConfiguration.preferences
        XCTAssertTrue(defaultPreferences.isFraudulentWebsiteWarningEnabled)
        XCTAssertFalse(workPreferences.isFraudulentWebsiteWarningEnabled, "The other profile's tab changed nothing")
    }

    func testTabConfiguration_givesEachProfileItsOwnPreferences() {
        let profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        defer {
            TotusWebsiteDataStores.shared.endPrivateBrowsing()
            DependencyHelperMock().reset()
        }
        let work = TotusProfile(name: "Work", color: .blue, proxy: Self.socks)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let provider = TabConfigurationProvider(profile: profile, tabManager: MockTabManager())
        let preferences = TotusWebPreferences(logger: MockLogger())
        let workTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        workTab.profileID = work.id
        let privateWorkTab = Tab(profile: profile, isPrivate: true, windowUUID: .XCTestDefaultUUID)
        privateWorkTab.profileID = work.id
        let defaultTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)

        let workConfiguration = provider.configuration(for: workTab, profiles: manager, preferences: preferences)
            .webViewConfiguration
        let privateConfiguration = provider.configuration(for: privateWorkTab, profiles: manager, preferences: preferences)
            .webViewConfiguration
        let defaultConfiguration = provider.configuration(for: defaultTab, profiles: manager, preferences: preferences)
            .webViewConfiguration
        let shared = provider.configuration(isPrivate: false).webViewConfiguration

        XCTAssertFalse(workConfiguration === shared)
        XCTAssertFalse(workConfiguration.preferences === shared.preferences)
        XCTAssertFalse(workConfiguration.preferences === defaultConfiguration.preferences)
        XCTAssertTrue(privateConfiguration.preferences === workConfiguration.preferences)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: workConfiguration.preferences), false)
        XCTAssertEqual(TotusWebKitSwitch.webTransport.isEnabled(in: workConfiguration.preferences), false)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: defaultConfiguration.preferences), true)
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: shared.preferences), true)
        XCTAssertTrue(workConfiguration.websiteDataStore
                      === TotusWebsiteDataStores.shared.store(forProfile: work.id, isPrivate: false))
    }

    func testTabConfiguration_givesAProfileWithATimeZoneThePoolOfThatZone() {
        let profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        defer { DependencyHelperMock().reset() }
        var work = TotusProfile(name: "Work", color: .blue)
        work.fingerprint = TotusFingerprintSettings(templateID: "iphone-16", seed: 1, timeZone: "Asia/Kathmandu")
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let provider = TabConfigurationProvider(profile: profile, tabManager: MockTabManager())
        let preferences = TotusWebPreferences(logger: MockLogger())
        let flagOn = MockProfilePrefs()
        flagOn.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let flagOff = MockProfilePrefs()
        flagOff.setBool(false, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let pools = TotusTimeZonePools()
        let workTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        workTab.profileID = work.id
        let defaultTab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        func timeZone(of tab: Tab, prefs: Prefs) -> String? {
            let configuration = provider.configuration(for: tab,
                                                       profiles: manager,
                                                       preferences: preferences,
                                                       fingerprint: TotusFingerprint(prefs: prefs),
                                                       timeZonePools: pools).webViewConfiguration
            return TotusTimeZonePools.timeZone(of: configuration)
        }

        XCTAssertEqual(timeZone(of: workTab, prefs: flagOn), "Asia/Kathmandu")
        XCTAssertNil(timeZone(of: defaultTab, prefs: flagOn))
        XCTAssertNil(timeZone(of: workTab, prefs: flagOff), "Not while the fingerprint feature is off")
        XCTAssertNil(TotusTimeZonePools.timeZone(of: provider.configuration(isPrivate: false).webViewConfiguration))
    }

    // MARK: - Helpers

    private func makeDataStores() -> TotusWebsiteDataStores {
        let defaultStore = self.defaultStore!
        return TotusWebsiteDataStores(
            makePersistentStore: { _ in .nonPersistent() },
            makeDefaultStore: { defaultStore },
            removePersistentStore: { [weak self] id in self?.removedStores.append(id) },
            persistentStoreIDs: { [weak self] in self?.websiteDataIDs ?? [] }
        )
    }

    private func makeManager() -> TotusProfileManager {
        let host = self.host!
        return TotusProfileManager(credentials: credentials,
                                   routes: routes,
                                   dataStores: dataStores,
                                   historyDatabases: historyDatabases,
                                   libraries: TotusProfileLibraries(),
                                   libraryStores: TotusProfileLibraryStores(notificationCenter: NotificationCenter()),
                                   siteImages: siteImages,
                                   requestCaches: requestCaches,
                                   notificationCenter: notificationCenter,
                                   logger: MockLogger(),
                                   isProtectedDataAvailable: { [weak self] in self?.protectedDataAvailable ?? true },
                                   tabHosts: { [host] in [host] })
    }

    private func makeTabData(profileID: UUID?) -> TabData {
        TabData(id: UUID(),
                title: "Example",
                siteUrl: "https://example.com/",
                faviconURL: nil,
                isPrivate: false,
                lastUsedTime: Date(timeIntervalSince1970: 1_800_000_000),
                createdAtTime: Date(timeIntervalSince1970: 1_800_000_000),
                temporaryDocumentSession: [:],
                profileID: profileID)
    }
}

/// A profile list kept in memory.
final class TotusMemoryProfileStore: TotusProfileStoring, @unchecked Sendable {
    var list: TotusProfileList
    var failsToLoad = false
    /// Thrown by `load()` instead of the generic read error, until the list is moved aside.
    var loadError: Error?
    var failsToSave = false
    var failsAfterSave = false
    var dataProfileIDs: [UUID] = []
    private(set) var removedData: [UUID] = []
    private(set) var removedDataBeforeLastSave = 0
    private(set) var listsMovedAside = 0

    init(list: TotusProfileList = .initial) {
        self.list = list
    }

    func load() throws -> TotusProfileList {
        if let loadError { throw loadError }
        if failsToLoad { throw CocoaError(.fileReadNoPermission) }
        return list
    }

    func save(_ list: TotusProfileList) throws {
        if failsToSave { throw CocoaError(.fileWriteUnknown) }
        removedDataBeforeLastSave = removedData.count
        self.list = list
        if failsAfterSave { throw CocoaError(.fileWriteUnknown) }
    }

    func removeData(for profileID: UUID) throws {
        removedData.append(profileID)
    }

    func profileIDsWithData() throws -> [UUID] {
        dataProfileIDs
    }

    func moveListAside() throws {
        listsMovedAside += 1
        failsToLoad = false
        loadError = nil
        list = .initial
    }
}

/// Proxy passwords kept in memory.
final class TotusMemoryProxyCredentialStore: TotusProxyCredentialStoring, @unchecked Sendable {
    var credentials: [UUID: TotusProxyCredential] = [:]
    var failsToRead = false
    var failingWrites: Set<Int> = []
    private(set) var writes = 0
    var undo: TotusCredentialUndo?
    var failsToClearUndo = false
    var failsToRecordUndo = false

    func credential(for profileID: UUID) throws -> TotusProxyCredential? {
        if failsToRead { throw TotusProxyCredentialError.keychain(errSecInteractionNotAllowed) }
        return credentials[profileID]
    }

    func setCredential(_ credential: TotusProxyCredential?, for profileID: UUID) throws {
        writes += 1
        if failingWrites.contains(writes) { throw TotusProxyCredentialError.keychain(errSecNotAvailable) }
        credentials[profileID] = credential
    }

    func undoRecord() throws -> TotusCredentialUndo? { undo }

    func setUndoRecord(_ record: TotusCredentialUndo?) throws {
        if (record == nil && failsToClearUndo) || (record != nil && failsToRecordUndo) {
            throw TotusProxyCredentialError.keychain(errSecNotAvailable)
        }
        undo = record
    }

    func removeAll() throws {
        credentials = [:]
        undo = nil
    }
}

/// Records what the manager asks of a window's tabs, with the number of proxy configurations the profile had then.
@MainActor
private final class RecordingTabHost: TotusProfileTabHosting {
    enum Event: Hashable {
        case tearDown(UUID?, proxies: Int)
        case restore(UUID?, proxies: Int)
        case remove(UUID)
    }

    private let routes: TotusProxyRoutes
    private(set) var events: [Event] = []
    var onEvent: (@MainActor (Event) -> Void)?

    init(routes: TotusProxyRoutes) {
        self.routes = routes
    }

    func totusTearDownWebViews(ofProfile profileID: UUID?) async {
        record(.tearDown(profileID, proxies: routes.configurations(forProfile: profileID).count))
    }

    func totusRestoreSelectedTab(ofProfile profileID: UUID?) {
        record(.restore(profileID, proxies: routes.configurations(forProfile: profileID).count))
    }

    func totusRemoveTabs(ofProfile profileID: UUID) async {
        record(.remove(profileID))
    }

    func totusClearTabsHistory(ofProfile profileID: UUID?) {}

    var tabProfileIDs: Set<UUID> = []

    func totusTabProfileIDs() -> Set<UUID> {
        tabProfileIDs
    }

    private func record(_ event: Event) {
        events.append(event)
        onEvent?(event)
    }
}

/// The notifications that make the homepage fetch its bookmarks and top sites, in the order they were posted.
private final class HomepageRefreshRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Notification.Name] = []
    private var observers: [NSObjectProtocol] = []
    private let notificationCenter: NotificationCenter

    var names: [Notification.Name] { lock.withLock { recorded } }

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
        observers = [Notification.Name.BookmarksUpdated, .TopSitesUpdated].map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                guard let self else { return }
                lock.withLock { recorded.append(notification.name) }
            }
        }
    }

    deinit {
        for observer in observers { notificationCenter.removeObserver(observer) }
    }
}
