// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import TabDataStore
import XCTest

@testable import Client

final class TotusTabProfileTests: TabManagerTestsBase {
    override func tearDown() async throws {
        let window = tabWindowUUID ?? .XCTestDefaultUUID
        await MainActor.run {
            TotusProfileManager.shared.start(store: TotusMemoryProfileStore())
            TotusProfileManager.shared.windowDidClose(window)
            TotusProfileRoutes.shared.activeProfileID = nil
            TotusWebsiteDataStores.shared.endPrivateBrowsing()
        }
        try await super.tearDown()
    }

    @MainActor
    func testPreserveTabs_savesEachTabsProfile() async throws {
        let work = UUID()
        let tabs = generateTabs(count: 2)
        tabs[1].profileID = work
        let subject = createSubject(tabs: tabs)
        subject.tabRestoreHasFinished = true

        subject.preserveTabs(immediate: true)
        try await Task.sleep(nanoseconds: sleepTime)

        let saved = try XCTUnwrap(mockTabStore.saveWindowData)
        XCTAssertEqual(saved.tabData.map(\.profileID), [nil, work])
    }

    @MainActor
    func testRestoreTabs_putsEachTabBackInItsProfile() {
        let testUUID = UUID()
        let subject = createSubject(windowUUID: testUUID)
        let work = UUID()
        let defaultTab = makeTabData(profileID: nil)
        let workTab = makeTabData(profileID: work)
        mockTabStore.fetchTabWindowData = WindowData(id: UUID(),
                                                     activeTabId: defaultTab.id,
                                                     tabData: [defaultTab, workTab])
        let expectation = XCTestExpectation(description: "The tabs were restored")

        subject.restoreTabs()

        AppEventQueue.wait(for: .tabRestoration(testUUID)) {
            ensureMainThread {
                let restoredDefault = subject.tabs.first { $0.tabUUID == defaultTab.id.uuidString }
                let restoredWork = subject.tabs.first { $0.tabUUID == workTab.id.uuidString }
                XCTAssertNotNil(restoredDefault)
                XCTAssertNil(restoredDefault?.profileID)
                XCTAssertEqual(restoredWork?.profileID, work)
                expectation.fulfill()
            }
        }
        wait(for: [expectation])
    }

    @MainActor
    func testAddTab_fromAnotherTab_belongsToItsProfile() {
        let subject = createSubject()
        let work = UUID()
        let parent = subject.addTab(zombie: true)
        XCTAssertNil(parent.profileID)
        parent.profileID = work

        XCTAssertEqual(subject.addTab(afterTab: parent, zombie: true).profileID, work)
        XCTAssertNil(subject.addTab(zombie: true).profileID)
    }

    @MainActor
    func testSelectTab_makesItsProfileTheWindowsCurrentProfile() {
        let work = TotusProfile(name: "Work", color: .blue)
        TotusProfileManager.shared.start(store: TotusMemoryProfileStore(list: TotusProfileList(profiles: [work])))
        let tabs = generateTabs(ofType: .privateAny, count: 2)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)

        subject.selectTab(tabs[1])
        XCTAssertEqual(TotusProfileManager.shared.currentProfileID(in: tabWindowUUID), work.id)
        XCTAssertEqual(TotusProfileRoutes.shared.activeProfileID, work.id)
        XCTAssertEqual(subject.addTab(zombie: true, isPrivate: true).profileID, work.id)

        subject.selectTab(tabs[0])
        XCTAssertNil(TotusProfileManager.shared.currentProfileID(in: tabWindowUUID))
        XCTAssertNil(TotusProfileRoutes.shared.activeProfileID)
        XCTAssertNil(subject.addTab(zombie: true, isPrivate: true).profileID)
    }

    @MainActor
    func testOpenNewTab_inAProfile_selectsANewTabOfIt() async {
        let work = TotusProfile(name: "Work", color: .blue)
        TotusProfileManager.shared.start(store: TotusMemoryProfileStore(list: TotusProfileList(profiles: [work])))
        let subject = createSubject(tabs: generateTabs(count: 1))

        let tab = subject.totusOpenNewTab(inProfile: work.id)

        XCTAssertEqual(tab.profileID, work.id)
        XCTAssertFalse(tab.isPrivate)
        XCTAssertTrue(subject.selectedTab === tab)
        XCTAssertEqual(subject.tabs.count, 2)
        XCTAssertEqual(TotusProfileManager.shared.currentProfileID(in: tabWindowUUID), work.id)

        let defaultTab = subject.totusOpenNewTab(inProfile: nil)
        XCTAssertNil(defaultTab.profileID)
        XCTAssertTrue(subject.selectedTab === defaultTab)
        XCTAssertNil(TotusProfileManager.shared.currentProfileID(in: tabWindowUUID))

        // The tab's web view made a store on disk for the profile.
        await tab.close()
        try? await TotusWebsiteDataStores.shared.removeData(forProfile: work.id)
    }

    private func makeTabData(profileID: UUID?) -> TabData {
        TabData(id: UUID(),
                title: "Example",
                siteUrl: "https://example.com/",
                faviconURL: "",
                isPrivate: false,
                lastUsedTime: Date(),
                createdAtTime: Date(),
                temporaryDocumentSession: [:],
                profileID: profileID)
    }
}
