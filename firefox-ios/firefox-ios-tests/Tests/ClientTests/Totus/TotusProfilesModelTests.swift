// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusProfilesModelTests: XCTestCase {
    private static let credential = TotusProxyCredential(username: "user", password: "secret")

    private var credentials: TotusMemoryProxyCredentialStore!
    private var store: TotusMemoryProfileStore!
    private var notificationCenter: NotificationCenter!
    private var manager: TotusProfileManager!
    private var openedTabs: [UUID] = []
    private var openedPages: [URL?] = []

    override func setUp() async throws {
        try await super.setUp()
        credentials = TotusMemoryProxyCredentialStore()
        store = TotusMemoryProfileStore()
        notificationCenter = NotificationCenter()
        openedTabs = []
        openedPages = []
        manager = TotusProfileManager(
            credentials: credentials,
            routes: TotusProxyRoutes(),
            dataStores: TotusWebsiteDataStores(makePersistentStore: { _ in .nonPersistent() },
                                               makeDefaultStore: { .nonPersistent() },
                                               removePersistentStore: { _ in }),
            libraries: TotusProfileLibraries(),
            libraryStores: TotusProfileLibraryStores(notificationCenter: NotificationCenter()),
            notificationCenter: notificationCenter,
            logger: MockLogger(),
            tabHosts: { [] }
        )
    }

    override func tearDown() async throws {
        credentials = nil
        store = nil
        notificationCenter = nil
        manager = nil
        try await super.tearDown()
    }

    func testProfiles_followTheManager() async throws {
        manager.start(store: store)
        let model = makeModel()
        XCTAssertEqual(model.profiles.map(\.id), [TotusProfile.defaultID])

        let work = TotusProfile(name: "Work", color: .blue)
        try await manager.save(work)

        XCTAssertEqual(model.profiles.map(\.id), [TotusProfile.defaultID, work.id])
    }

    func testDisplayName_ofTheUnnamedDefaultProfile_isLocalized() {
        XCTAssertEqual(TotusProfilesModel.displayName(of: .makeDefault()), TotusStrings.Profiles.defaultName)
        var named = TotusProfile.makeDefault()
        named.name = "Personal"
        XCTAssertEqual(TotusProfilesModel.displayName(of: named), "Personal")
    }

    func testProxySummary_namesTheTypeAndServer() {
        var profile = TotusProfile(name: "Work", color: .blue)
        XCTAssertEqual(TotusProfilesModel.proxySummary(of: profile), TotusStrings.Profiles.direct)

        profile.proxy = TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080)
        XCTAssertEqual(TotusProfilesModel.proxySummary(of: profile), "SOCKS5 · proxy.example:1080")
        profile.proxy = TotusProxySettings(kind: .https, host: "[2001:db8::1]", port: 443)
        XCTAssertEqual(TotusProfilesModel.proxySummary(of: profile), "HTTPS · [2001:db8::1]:443")
        profile.proxy = TotusProxySettings(kind: .http, host: "2001:db8::1", port: 8080)
        XCTAssertEqual(TotusProfilesModel.proxySummary(of: profile), "HTTP · [2001:db8::1]:8080")
    }

    func testAdd_startsADraftInAColorNoProfileHas() {
        store.list = TotusProfileList(profiles: [TotusProfile(name: "Work", color: .blue)])
        manager.start(store: store)
        let model = makeModel()

        model.add()

        XCTAssertEqual(model.editing?.isNew, true)
        XCTAssertEqual(model.editing?.color, .green)
    }

    func testAdd_startsADraftWithAFingerprintTemplateOfTheDevice() throws {
        let iPhone15 = TotusDeviceDescription(family: .iPhone, screenWidth: 393, screenHeight: 852, scale: 3)
        manager.start(store: store)
        let model = TotusProfilesModel(manager: manager,
                                       notificationCenter: notificationCenter,
                                       device: iPhone15,
                                       offersFingerprint: true) { _, _ in }

        model.add()

        let fingerprint = try XCTUnwrap(model.editing?.fingerprint)
        XCTAssertTrue(fingerprint.isEnabled)
        XCTAssertEqual(TotusDeviceTemplate.template(withID: fingerprint.templateID)?.device, iPhone15)
        XCTAssertEqual(model.editing?.webRTC, .allowed)
    }

    func testAdd_withoutTheFingerprintFeature_startsADraftWithoutAFingerprint() {
        manager.start(store: store)
        let model = TotusProfilesModel(manager: manager,
                                       notificationCenter: notificationCenter,
                                       offersFingerprint: false) { _, _ in }

        model.add()

        XCTAssertNotNil(model.editing)
        XCTAssertNil(model.editing?.fingerprint)
    }

    func testEdit_keepsTheProfilesFingerprint() {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let model = makeModel()

        model.edit(work)

        XCTAssertNil(model.editing?.fingerprint)
    }

    func testEdit_showsTheSavedPassword() {
        let work = TotusProfile(name: "Work", color: .blue, proxy: makeProxy(hasCredential: true))
        credentials.credentials[work.id] = Self.credential
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let model = makeModel()

        model.edit(work)

        XCTAssertEqual(model.editing?.id, work.id)
        XCTAssertEqual(model.editing?.username, "user")
        XCTAssertEqual(model.editing?.password, "secret")
    }

    func testSave_addsTheProfileWithItsPasswordInTheKeychainAndClosesTheEditor() async throws {
        manager.start(store: store)
        let model = makeModel()
        model.add()
        var draft = try XCTUnwrap(model.editing)
        draft.name = "Work"
        draft.usesProxy = true
        draft.proxyKind = .socks5
        draft.host = "proxy.example"
        draft.port = "1080"
        draft.username = "user"
        draft.password = "secret"

        await model.save(draft)

        XCTAssertNil(model.editing)
        XCTAssertNil(model.failure)
        let saved = try XCTUnwrap(store.list.profile(withID: draft.id))
        XCTAssertEqual(saved.proxy, makeProxy(hasCredential: true))
        XCTAssertEqual(credentials.credentials[draft.id], Self.credential)
        XCTAssertEqual(model.profiles.last?.id, draft.id)
    }

    func testSave_whenItFails_keepsTheEditorOpen() async throws {
        manager.start(store: store)
        let model = makeModel()
        model.add()
        var draft = try XCTUnwrap(model.editing)
        draft.name = "Work"
        store.failsToSave = true

        await model.save(draft)

        XCTAssertEqual(model.editing?.id, draft.id)
        XCTAssertEqual(model.failure, TotusStrings.Profiles.saveFailed)
        XCTAssertEqual(model.profiles.count, 1)
    }

    func testDuplicate_copiesTheSettingsAndPasswordButNotTheID() async throws {
        let work = TotusProfile(name: "Work", color: .red, note: "n", proxy: makeProxy(hasCredential: true))
        credentials.credentials[work.id] = Self.credential
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let model = makeModel()

        await model.duplicate(work)

        let copy = try XCTUnwrap(model.profiles.last)
        XCTAssertNotEqual(copy.id, work.id)
        XCTAssertEqual(copy.name, String(format: TotusStrings.Profiles.copyName, "Work"))
        XCTAssertEqual(copy.color, .red)
        XCTAssertEqual(copy.note, "n")
        XCTAssertEqual(copy.proxy, makeProxy(hasCredential: true))
        XCTAssertEqual(credentials.credentials[copy.id], Self.credential)
    }

    func testDuplicate_ofTheUnnamedDefaultProfile_namesTheCopy() async throws {
        manager.start(store: store)
        let model = makeModel()

        await model.duplicate(.makeDefault())

        let copy = try XCTUnwrap(model.profiles.last)
        XCTAssertFalse(copy.isDefault)
        XCTAssertEqual(copy.name, String(format: TotusStrings.Profiles.copyName, TotusStrings.Profiles.defaultName))
        XCTAssertNil(copy.proxy)
        XCTAssertNil(credentials.credentials[copy.id])
    }

    func testRemove_deletesTheProfile() async {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let model = makeModel()

        await model.remove(work)

        XCTAssertEqual(model.profiles.map(\.id), [TotusProfile.defaultID])
        XCTAssertEqual(store.removedData, [work.id])
        XCTAssertNil(model.failure)

        await model.remove(.makeDefault())
        XCTAssertEqual(model.failure, TotusStrings.Profiles.removeFailed)
    }

    func testAskToRemove_saysWhatTheProfilesOwnLibraryHolds() async {
        let work = TotusProfile(name: "Work", color: .blue)
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let contents = TotusLibraryContents(bookmarks: 3, pinnedSites: 1, readingList: 0)
        let model = TotusProfilesModel(manager: manager,
                                       notificationCenter: notificationCenter,
                                       libraryContents: { $0 == work.id ? contents : TotusLibraryContents() },
                                       openTab: { _, _ in })

        await model.askToRemove(.makeDefault())
        XCTAssertNil(model.removal)

        await model.askToRemove(work)
        XCTAssertEqual(model.removal, TotusProfileRemoval(profile: work, contents: contents))
    }

    func testRemovalMessage_mentionsTheOwnLibraryOnlyWhenItHoldsSomething() {
        let work = TotusProfile(name: "Work", color: .blue)
        let empty = TotusProfileRemoval(profile: work, contents: TotusLibraryContents())
        let full = TotusProfileRemoval(profile: work,
                                       contents: TotusLibraryContents(bookmarks: 3, pinnedSites: 1, readingList: 0))

        XCTAssertEqual(TotusProfilesModel.removalMessage(for: empty), TotusStrings.Profiles.deleteMessage)
        XCTAssertEqual(TotusProfilesModel.removalMessage(for: full),
                       TotusStrings.Profiles.deleteMessage + " "
                       + String(format: TotusStrings.Profiles.deleteLibraryMessage, 3, 1, 0))
    }

    func testBookmarksLibraryTitle_namesTheWindowsLibraryOnceThereAreProfiles() async throws {
        manager.start(store: store)
        let window = WindowUUID()
        XCTAssertNil(manager.bookmarksLibraryTitle(in: window))

        let separate = TotusProfile(name: "Work", color: .blue)
        let sharing = TotusProfile(name: "Home", color: .green, sharesBookmarks: true)
        try await manager.save(separate)
        try await manager.save(sharing)

        XCTAssertEqual(manager.bookmarksLibraryTitle(in: window), TotusStrings.Profiles.libraryDefault)
        manager.didSelectTab(ofProfile: separate.id, in: window)
        XCTAssertEqual(manager.bookmarksLibraryTitle(in: window), TotusStrings.Profiles.librarySeparate)
        manager.didSelectTab(ofProfile: sharing.id, in: window)
        XCTAssertEqual(manager.bookmarksLibraryTitle(in: window), TotusStrings.Profiles.libraryShared)
    }

    func testOpenNewTab_asksForATabInTheProfile() {
        manager.start(store: store)
        let model = makeModel()
        let work = TotusProfile(name: "Work", color: .blue)

        model.openNewTab(in: work)

        XCTAssertEqual(openedTabs, [work.id])
        XCTAssertEqual(openedPages, [nil])
    }

    func testOpenSelfCheck_asksForATabInTheProfileWithTheSelfCheckPage() {
        manager.start(store: store)
        let model = makeModel()
        let work = TotusProfile(name: "Work", color: .blue)

        model.openSelfCheck(in: work)

        XCTAssertEqual(openedTabs, [work.id])
        XCTAssertEqual(openedPages, [URL(string: "internal://local/totus/self-check")])
    }

    func testFeatureFlag_isOnByDefault() {
        let prefs = MockProfilePrefs()
        XCTAssertTrue(TotusFeatureFlags(prefs: prefs).isEnabled(.profiles))
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .profiles))
        XCTAssertFalse(TotusFeatureFlags(prefs: prefs).isEnabled(.profiles))
    }

    func testFingerprintFeatureFlag_isOffByDefault() {
        let prefs = MockProfilePrefs()
        XCTAssertFalse(TotusFeatureFlags(prefs: prefs).isEnabled(.fingerprint))
        XCTAssertFalse(TotusFeatureFlags(prefs: nil).isEnabled(.fingerprint))
        prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
        XCTAssertTrue(TotusFeatureFlags(prefs: prefs).isEnabled(.fingerprint))
    }

    private func makeModel() -> TotusProfilesModel {
        TotusProfilesModel(manager: manager, notificationCenter: notificationCenter) { [weak self] profile, page in
            self?.openedTabs.append(profile.id)
            self?.openedPages.append(page)
        }
    }

    private func makeProxy(hasCredential: Bool) -> TotusProxySettings {
        TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080, hasCredential: hasCredential)
    }
}
