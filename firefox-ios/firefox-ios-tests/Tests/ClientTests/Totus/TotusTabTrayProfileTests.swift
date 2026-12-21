// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import SiteImageView
import XCTest

@testable import Client

final class TotusTabTrayProfileTests: TabManagerTestsBase {
    private let work = TotusProfile(name: "Work", color: .blue)

    override func tearDown() async throws {
        let window = tabWindowUUID ?? .XCTestDefaultUUID
        await MainActor.run {
            TotusProfileManager.shared.start(store: TotusMemoryProfileStore())
            TotusProfileManager.shared.windowDidClose(window)
            TotusProfileRoutes.shared.activeProfileID = nil
        }
        try await super.tearDown()
    }

    func testTabOrder_mapsTheListedIndicesToThoseOfAllTheTabs() throws {
        let items = (0..<5).map { _ in NSObject() }
        let listed = [items[0], items[2], items[4]]

        let down = try XCTUnwrap(TotusTabOrder.indices(from: 0, to: 2, of: listed, in: items))
        XCTAssertEqual(down.from, 0)
        XCTAssertEqual(down.to, 4)
        let up = try XCTUnwrap(TotusTabOrder.indices(from: 2, to: 1, of: listed, in: items))
        XCTAssertEqual(up.from, 4)
        XCTAssertEqual(up.to, 2)
        XCTAssertNil(TotusTabOrder.indices(from: 0, to: 3, of: listed, in: items))
        XCTAssertNil(TotusTabOrder.indices(from: 0, to: 1, of: [items[0], NSObject()], in: items))
    }

    @MainActor
    func testTrayTabs_listTheCurrentProfilesTabs_orThoseOfEveryProfileMarked() {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 3)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        XCTAssertTrue(profiles.separatesTabsByProfile)
        XCTAssertEqual(subject.totusTrayTabs(isPrivate: false), [tabs[0], tabs[2]])
        XCTAssertEqual(subject.totusCurrentProfileTabs(isPrivate: false), [tabs[0], tabs[2]])
        XCTAssertNil(profiles.trayMark(of: tabs[1], in: tabWindowUUID), "Only the tabs of every profile are marked")
        XCTAssertEqual(profiles.trayChoice(in: tabWindowUUID), .profile(TotusProfile.defaultID))

        profiles.setTrayShowsAllProfiles(true, in: tabWindowUUID)

        XCTAssertEqual(subject.totusTrayTabs(isPrivate: false), tabs)
        XCTAssertEqual(
            subject.totusCurrentProfileTabs(isPrivate: false),
            [tabs[0], tabs[2]],
            "The toolbar and swipes keep to the current profile"
        )
        XCTAssertEqual(profiles.trayMark(of: tabs[1], in: tabWindowUUID),
                       TotusTabProfileMark(name: "Work", color: .blue))
        XCTAssertEqual(profiles.trayMark(of: tabs[0], in: tabWindowUUID),
                       TotusTabProfileMark(name: TotusStrings.Profiles.defaultName, color: .gray))
        XCTAssertEqual(profiles.trayChoice(in: tabWindowUUID), .allProfiles)
        XCTAssertEqual(subject.totusTrayTabs(isPrivate: true), [])
    }

    @MainActor
    func testTrayTabs_withASingleProfile_listEveryTab() {
        let profiles = TotusProfileManager.shared
        profiles.start(store: TotusMemoryProfileStore())
        let tabs = generateTabs(count: 2)
        tabs[1].profileID = UUID()
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])
        profiles.setTrayShowsAllProfiles(true, in: tabWindowUUID)

        XCTAssertFalse(profiles.separatesTabsByProfile)
        XCTAssertEqual(subject.totusTrayTabs(isPrivate: false), tabs)
        XCTAssertNil(profiles.trayMark(of: tabs[0], in: tabWindowUUID))
    }

    @MainActor
    func testListedProfile_ofAProfileNoLongerInTheList_isTheDefault() {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 2)
        tabs[1].profileID = UUID()
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        XCTAssertEqual(profiles.listedProfileID(of: tabs[1]), TotusProfile.defaultID)
        XCTAssertEqual(subject.totusTrayTabs(isPrivate: false), tabs)
    }

    @MainActor
    func testShowInTray_anotherProfile_selectsItsMostRecentTabOfThePanelsMode() async {
        let profiles = startWithWorkProfile()
        keepPrivateTabs()
        let tabs = generateTabs(count: 3) + generateTabs(ofType: .privateAny, count: 1)
        for (tab, time) in zip(tabs[1...], [10, 20, 30] as [Timestamp]) {
            tab.profileID = work.id
            tab.lastExecutedTime = time
        }
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        profiles.showInTray(.profile(work.id), tabManager: subject, preferringPrivate: false)

        XCTAssertTrue(subject.selectedTab === tabs[2])
        XCTAssertEqual(profiles.currentProfileID(in: tabWindowUUID), work.id)
        XCTAssertEqual(subject.totusTrayTabs(isPrivate: false), [tabs[1], tabs[2]])

        profiles.showInTray(.profile(TotusProfile.defaultID), tabManager: subject, preferringPrivate: true)

        XCTAssertTrue(subject.selectedTab === tabs[0], "Without a private tab, a normal one")
        XCTAssertNil(profiles.currentProfileID(in: tabWindowUUID))

        await closeTabs(of: subject, inProfile: work.id)
    }

    @MainActor
    func testShowInTray_aProfileWithoutTabs_opensOneInIt() async {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 1)
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        profiles.showInTray(.profile(work.id), tabManager: subject, preferringPrivate: true)

        XCTAssertEqual(subject.tabs.count, 2)
        XCTAssertEqual(subject.selectedTab?.profileID, work.id)
        XCTAssertEqual(subject.selectedTab?.isPrivate, false)
        XCTAssertEqual(profiles.currentProfileID(in: tabWindowUUID), work.id)

        await closeTabs(of: subject, inProfile: work.id)
    }

    @MainActor
    func testShowInTray_allProfiles_andBack_keepsTheSelectedTab() {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 2)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        profiles.showInTray(.allProfiles, tabManager: subject, preferringPrivate: false)
        XCTAssertTrue(profiles.trayShowsAllProfiles(in: tabWindowUUID))
        profiles.showInTray(.profile(TotusProfile.defaultID), tabManager: subject, preferringPrivate: false)

        XCTAssertFalse(profiles.trayShowsAllProfiles(in: tabWindowUUID))
        XCTAssertTrue(subject.selectedTab === tabs[0])
        XCTAssertEqual(subject.tabs.count, 2)
    }

    @MainActor
    func testReorderTabs_amongTheListedTabs_movesThemAmongAllTheTabs() {
        startWithWorkProfile()
        let tabs = generateTabs(count: 5)
        tabs[1].profileID = work.id
        tabs[3].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        subject.totusReorderTabs(isPrivate: false,
                                 fromIndex: 0,
                                 toIndex: 2,
                                 among: subject.totusTrayTabs(isPrivate: false))

        XCTAssertEqual(subject.tabs, [tabs[1], tabs[2], tabs[3], tabs[4], tabs[0]])
        XCTAssertTrue(subject.selectedTab === tabs[0])
    }

    @MainActor
    func testRemoveSelectedTab_selectsANeighbourOfItsProfile() {
        startWithWorkProfile()
        let tabs = generateTabs(count: 3)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        subject.removeTab(tabs[0].tabUUID)

        XCTAssertTrue(subject.selectedTab === tabs[2])
    }

    @MainActor
    func testRemoveTheLastTabOfAProfile_opensANewTabInIt() async {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 2)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[1])

        subject.removeTab(tabs[1].tabUUID)

        XCTAssertEqual(subject.tabs.count, 2)
        XCTAssertEqual(subject.selectedTab?.profileID, work.id)
        XCTAssertFalse(subject.selectedTab === tabs[0])
        XCTAssertEqual(profiles.currentProfileID(in: tabWindowUUID), work.id)

        await closeTabs(of: subject, inProfile: work.id)
    }

    @MainActor
    func testRemoveAllTrayTabs_closesOnlyThoseOfTheCurrentProfile() {
        startWithWorkProfile()
        let tabs = generateTabs(count: 3)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])

        subject.totusRemoveAllTrayTabs(isPrivateMode: false)

        XCTAssertEqual(subject.tabs.count, 2)
        XCTAssertTrue(subject.tabs.contains { $0 === tabs[1] })
        XCTAssertNil(subject.selectedTab?.profileID)
        XCTAssertFalse(tabs.contains { $0 === subject.selectedTab }, "A new tab of the profile is selected")
    }

    @MainActor
    func testRemoveAllTrayTabs_whileListingEveryProfile_closesAllTheTabs() {
        let profiles = startWithWorkProfile()
        let tabs = generateTabs(count: 3)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)
        subject.selectTab(tabs[0])
        profiles.setTrayShowsAllProfiles(true, in: tabWindowUUID)

        subject.totusRemoveAllTrayTabs(isPrivateMode: false)

        XCTAssertEqual(subject.tabs.count, 1)
        XCTAssertFalse(tabs.contains { $0 === subject.selectedTab })
    }

    @MainActor
    func testRemoveAllPrivateTrayTabs_keepsTheSelectedNormalTab() {
        startWithWorkProfile()
        keepPrivateTabs()
        let normalTabs = generateTabs(count: 1)
        let privateTabs = generateTabs(ofType: .privateAny, count: 2)
        privateTabs[1].profileID = work.id
        let subject = createSubject(tabs: normalTabs + privateTabs)
        subject.selectTab(normalTabs[0])

        subject.totusRemoveAllTrayTabs(isPrivateMode: true)

        XCTAssertEqual(subject.privateTabs, [privateTabs[1]])
        XCTAssertTrue(subject.selectedTab === normalTabs[0])
    }

    @MainActor
    func testRemoveNormalTabsOlderThan_closesOnlyTheListedTabs() {
        startWithWorkProfile()
        let tabs = generateTabs(ofType: .normalOlderLastMonth, count: 3)
        tabs[1].profileID = work.id
        let subject = createSubject(tabs: tabs)

        subject.removeNormalTabsOlderThan(period: .oneWeek, currentDate: testDate)

        XCTAssertEqual(subject.tabs.count, 2)
        XCTAssertTrue(subject.tabs.contains { $0 === tabs[1] })
        XCTAssertNil(subject.selectedTab?.profileID)
        XCTAssertFalse(tabs.contains { $0 === subject.selectedTab })
    }

    @MainActor
    func testAnnounceSwitch_postsTheWindow() {
        let profiles = startWithWorkProfile()
        let window = WindowUUID()
        profiles.didSelectTab(ofProfile: work.id, in: window)
        let posted = expectation(forNotification: TotusProfileManager.didSwitchWindowProfileNotification,
                                 object: profiles) { notification in
            notification.windowUUID == window
        }

        profiles.announceSwitch(in: window)

        wait(for: [posted], timeout: 1)
        XCTAssertEqual(profiles.currentProfileName(in: window), "Work")
        profiles.windowDidClose(window)
    }

    @MainActor
    func testTabModel_marked_keepsTheRestOfTheModel() {
        let model = TabModel.emptyState(tabUUID: "tab", title: "Title")
        let mark = TotusTabProfileMark(name: "Work", color: .blue)

        let scope = SiteImageScope(profileID: work.id, isPrivate: false)

        let marked = model.totusMarked(mark, imageScope: scope)

        XCTAssertEqual(marked.totusProfileMark, mark)
        XCTAssertEqual(marked.totusImageScope, scope)
        XCTAssertNotEqual(marked, model, "The tray redraws a tab whose mark changed")
        var unmarked = marked.totusMarked(nil, imageScope: scope)
        unmarked.totusImageScope = nil
        XCTAssertEqual(unmarked, model)
    }

    @MainActor
    func testBadgeAccessibilityLabel_namesTheProfile() {
        let mark = TotusTabProfileMark(name: "Work", color: .blue)

        XCTAssertEqual(TotusTabProfileBadgeView.accessibilityLabel("Title", with: nil), "Title")
        XCTAssertEqual(TotusTabProfileBadgeView.accessibilityLabel("Title", with: mark),
                       String(format: TotusStrings.Profiles.trayTabProfile, "Title", "Work"))
    }

    @MainActor
    func testHeader_isHiddenWithASingleProfile() {
        let header = TotusTabTrayProfileHeader()

        header.update(profiles: [TotusProfile.makeDefault()], choice: .profile(TotusProfile.defaultID))
        XCTAssertTrue(header.isHidden)
        XCTAssertEqual(header.preferredHeight, 0)

        header.update(profiles: [TotusProfile.makeDefault(), work], choice: .allProfiles)
        XCTAssertFalse(header.isHidden)
        XCTAssertGreaterThan(header.preferredHeight, 0)
    }

    // MARK: - Helpers

    @MainActor
    @discardableResult
    private func startWithWorkProfile() -> TotusProfileManager {
        let profiles = TotusProfileManager.shared
        profiles.start(store: TotusMemoryProfileStore(list: TotusProfileList(profiles: [work])))
        return profiles
    }

    /// Keeps private tabs open when a normal tab is selected.
    private func keepPrivateTabs() {
        mockProfile.prefs.setBool(false, forKey: PrefsKeys.Settings.closePrivateTabs)
    }

    /// Closes the web views made for the profile's tabs and deletes the data store they made on disk.
    @MainActor
    private func closeTabs(of subject: TabManagerImplementation, inProfile profileID: UUID) async {
        for tab in subject.tabs where tab.profileID == profileID {
            await tab.close()
        }
        try? await TotusWebsiteDataStores.shared.removeData(forProfile: profileID)
    }
}
