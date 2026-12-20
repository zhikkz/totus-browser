// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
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
    private var routes: TotusProfileRoutes!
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
        routes = TotusProfileRoutes()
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
        routes.setAvailable(true, forProfile: nil)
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

    func testRoute_expiresWhenItsProfileIsRemoved() {
        let work = UUID()
        routes.setAvailable(true, forProfile: nil)
        let beforeStart = routes.configure(.ephemeral, forProfile: work)
        routes.setAvailable(true, forProfile: work)
        XCTAssertFalse(beforeStart.isCurrent)

        let defaultRoute = routes.configure(.ephemeral, forProfile: nil)
        let workRoute = routes.configure(.ephemeral, forProfile: work)
        XCTAssertEqual(workRoute.profileID, work)
        routes.removeProfile(work)
        XCTAssertTrue(defaultRoute.isCurrent)
        XCTAssertFalse(workRoute.isCurrent)

        routes.setAvailable(true, forProfile: work)
        let beforeRemoval = routes.configure(.ephemeral, forProfile: work)
        XCTAssertTrue(beforeRemoval.isCurrent)
        routes.removeProfile(work)
        XCTAssertFalse(beforeRemoval.isCurrent)
    }

    func testRoute_ofTheDefaultProfile_isTheSameByItsIDOrNil() {
        let byID = routes.configure(.ephemeral, forProfile: TotusProfileRoutes.defaultProfileID)
        let byNil = routes.configure(.ephemeral, forProfile: nil)
        XCTAssertNil(byID.profileID)
        XCTAssertNil(byNil.profileID)
        routes.setAvailable(true, forProfile: nil)
        XCTAssertFalse(byID.isCurrent)
        XCTAssertFalse(byNil.isCurrent)
    }

    func testSlot_keepsASessionPerProfileUntilTheProfileChanges() {
        let work = UUID()
        routes.setAvailable(true, forProfile: nil)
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

        routes.setAvailable(true, forProfile: work)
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

    func testStores_ofAnUnavailableProfile_cannotConnect() {
        let work = UUID()
        XCTAssertEqual(dataStores.store(forProfile: work, isPrivate: false).proxyConfigurations.map(\.allowFailover),
                       [false])
        XCTAssertEqual(dataStores.store(forProfile: work, isPrivate: true).proxyConfigurations.map(\.allowFailover),
                       [false])
        XCTAssertEqual(dataStores.store(forProfile: nil, isPrivate: false).proxyConfigurations.map(\.allowFailover),
                       [false])
    }

    func testEndPrivateBrowsing_givesTheNextPrivateTabANewStore() {
        let work = UUID()
        dataStores.setAvailable(true, forProfile: work)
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
        dataStores.setAvailable(true, forProfile: work)
        let normal = dataStores.store(forProfile: work, isPrivate: false)

        try await dataStores.removeData(forProfile: TotusProfile.defaultID)
        XCTAssertEqual(removedStores, [])
        try await dataStores.removeData(forProfile: work)
        XCTAssertEqual(removedStores, [work])
        XCTAssertEqual(dataStores.profileID(of: normal), TotusProfile.unknownID)
        XCTAssertTrue(dataStores.store(forProfile: nil, isPrivate: false) === defaultStore)
    }

    // MARK: - Manager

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

        let tornDown: [RecordingTabHost.Event] = [.tearDown(nil, available: true), .tearDown(work.id, available: true)]
        XCTAssertEqual(eventsAtChange, tornDown)
        XCTAssertEqual(host.events, tornDown + [.restore(nil, available: true), .restore(work.id, available: true)])
    }

    func testSave_renamingAProfile_keepsTheWebViews() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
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

    func testSave_aFraudWarningChange_reloadsTheProfilesWebViewsButKeepsItsSession() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        let manager = makeManager()
        manager.start(store: store)
        let route = routes.configure(.ephemeral, forProfile: work.id)
        var changed = work
        changed.warnsOfFraudulentWebsites = false

        try await manager.save(changed)

        XCTAssertEqual(host.events, [.tearDown(work.id, available: true), .restore(work.id, available: true)])
        XCTAssertTrue(route.isCurrent, "The session stays")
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
                       [.tearDown(home.id, available: true), .restore(home.id, available: true)],
                       "The profile stays available")
        XCTAssertTrue(route.isCurrent, "Its connections stay")
        XCTAssertFalse(manager.pagePolicy(inProfile: home.id).allowsWebRTC)
    }

    func testPagePolicy_followsTheProfile() {
        let work = TotusProfile(name: "Work", color: .blue, warnsOfFraudulentWebsites: false)
        let calls = TotusProfile(name: "Calls", color: .green, webRTC: .allowed)
        let quiet = TotusProfile(name: "Quiet", color: .red, webRTC: .off)
        store.list = TotusProfileList(profiles: [work, calls, quiet])
        let manager = makeManager()
        manager.start(store: store)

        XCTAssertTrue(manager.pagePolicy(inProfile: nil).allowsWebRTC)
        XCTAssertFalse(manager.pagePolicy(inProfile: work.id).warnsOfFraudulentWebsites)
        XCTAssertTrue(manager.pagePolicy(inProfile: calls.id).allowsWebRTC)
        XCTAssertFalse(manager.pagePolicy(inProfile: quiet.id).allowsWebRTC)
        XCTAssertEqual(manager.pagePolicy(inProfile: UUID()), .unknownProfile)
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
        XCTAssertFalse(routes.isAvailable(work.id))
    }

    func testUpgrade_staysOfflineUntilConsentIsSaved() async throws {
        let work = TotusProfile(name: "Work", color: .blue, webRTC: .off)
        store.list = TotusProfileList(profiles: [work])
        store.list.needsNetworkConsent = true
        let manager = makeManager()
        manager.start(store: store)
        let blocked = dataStores.store(forProfile: work.id, isPrivate: true)
        let prompt = TotusProfileListPrompt(state: manager.listState)
        XCTAssertEqual(prompt?.actions, [.stayOffline, .allowNetworking])
        await manager.retryLoading()
        XCTAssertFalse(routes.isAvailable(nil))
        XCTAssertFalse(routes.isAvailable(work.id))
        XCTAssertFalse(blocked.proxyConfigurations.isEmpty)
        store.failsToSave = true
        do {
            try await manager.allowSystemNetworking()
            XCTFail("Expected the save to fail")
        } catch {}
        XCTAssertEqual(manager.listState, .needsNetworkConsent)
        XCTAssertTrue(store.list.needsNetworkConsent)
        store.failsToSave = false
        try await manager.allowSystemNetworking()
        XCTAssertTrue(routes.isAvailable(nil))
        XCTAssertTrue(routes.isAvailable(work.id))
        XCTAssertTrue(blocked.proxyConfigurations.isEmpty)
        XCTAssertFalse(store.list.needsNetworkConsent)
        XCTAssertEqual(manager.listState, .ready)
    }

    func testStart_corruptFileNeverBecomesAFreshInstall() async throws {
        let file = TotusProfileFileStore(directory: historyRoot)
        try FileManager.default.createDirectory(at: historyRoot, withIntermediateDirectories: true)
        let broken = Data("{".utf8)
        try broken.write(to: file.fileURL)
        for _ in 0..<2 {
            let manager = makeManager()
            manager.start(store: file)
            XCTAssertFalse(routes.isAvailable(routes.activeProfileID))
            XCTAssertEqual(defaultStore.proxyConfigurations.map(\.allowFailover), [false])
            do {
                try await manager.save(.makeDefault())
                XCTFail("An edit must not replace the corrupt file")
            } catch TotusProfileError.unavailable {}
            XCTAssertTrue(try Data(contentsOf: file.fileURL) == broken)
        }
    }

    func testStart_unreadableListBlocksBothStacksAndEditsUntilUnlock() async throws {
        let home = TotusProfile.makeDefault()
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [home, work])
        store.failsToLoad = true
        let manager = makeManager()
        let privateStore = dataStores.store(forProfile: nil, isPrivate: true)
        manager.start(store: store)
        await manager.retryLoading()
        XCTAssertFalse(routes.isAvailable(routes.activeProfileID))
        XCTAssertFalse(routes.isAvailable(work.id))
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
        await manager.retryLoading()
        XCTAssertEqual(manager.list, store.list)
        XCTAssertTrue(routes.isAvailable(work.id))
        XCTAssertEqual(host.events, [.tearDown(nil, available: false), .restore(nil, available: true),
                                     .tearDown(work.id, available: false), .restore(work.id, available: true)])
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
        XCTAssertFalse(routes.isAvailable(routes.activeProfileID))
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
        XCTAssertEqual(host.events, [.tearDown(nil, available: false), .restore(nil, available: true),
                                     .tearDown(work.id, available: false), .restore(work.id, available: true)])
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

    func testResetProfiles_leavesTheDefaultProfileAndDeletesEveryOtherProfilesData() async throws {
        let withDatabases = UUID()
        let withWebsiteData = UUID()
        let withTabs = UUID()
        store.loadError = CocoaError(.fileReadCorruptFile)
        store.dataProfileIDs = [withDatabases]
        websiteDataIDs = [withWebsiteData, TotusProfile.defaultID]
        host.tabProfileIDs = [withTabs]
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
        XCTAssertTrue(routes.isAvailable(routes.activeProfileID), "The default profile connects directly")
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

    func testRemove_closesTheTabsBeforeDeletingTheProfilesData() async throws {
        let work = TotusProfile(name: "Work", color: .blue)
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
        XCTAssertFalse(routes.isAvailable(work.id))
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
        let work = TotusProfile(name: "Work", color: .blue, webRTC: .off)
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
        return TotusProfileManager(routes: routes,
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

@MainActor
private final class RecordingTabHost: TotusProfileTabHosting {
    enum Event: Hashable {
        case tearDown(UUID?, available: Bool)
        case restore(UUID?, available: Bool)
        case remove(UUID)
    }

    private let routes: TotusProfileRoutes
    private(set) var events: [Event] = []
    var onEvent: (@MainActor (Event) -> Void)?

    init(routes: TotusProfileRoutes) {
        self.routes = routes
    }

    func totusTearDownWebViews(ofProfile profileID: UUID?) async {
        record(.tearDown(profileID, available: routes.isAvailable(profileID)))
    }

    func totusRestoreSelectedTab(ofProfile profileID: UUID?) {
        record(.restore(profileID, available: routes.isAvailable(profileID)))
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
