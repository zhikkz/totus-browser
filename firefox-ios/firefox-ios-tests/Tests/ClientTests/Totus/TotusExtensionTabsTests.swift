// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionTabsTests: XCTestCase {
    private let work = UUID()
    private let home = UUID()
    private let first = WindowUUID()
    private let second = WindowUUID()
    private var managers: [TotusRecordingTabManager] = []
    private var activeWindow: WindowUUID?
    private var profile: MockProfile?

    override func setUp() async throws {
        try await super.setUp()
        DependencyHelperMock().bootstrapDependencies()
        profile = makeProfile()
        managers = [TotusRecordingTabManager(windowUUID: first), TotusRecordingTabManager(windowUUID: second)]
        activeWindow = nil
    }

    override func tearDown() async throws {
        managers = []
        profile = nil
        DependencyHelperMock().reset()
        try await super.tearDown()
    }

    func testWindows_areTheProfilesTabsByWindowAndPrivacy_theActiveWindowFirst() {
        let subject = makeSubject()
        makeTab(work, in: managers[0], selected: true)
        makeTab(home, in: managers[0])
        makeTab(work, in: managers[0], isPrivate: true)
        makeTab(work, in: managers[1])
        activeWindow = second

        XCTAssertEqual(subject.windows(ofProfile: work).map(\.key),
                       [key(second, work), key(first, work), key(first, work, isPrivate: true)])
        XCTAssertEqual(subject.windows(ofProfile: home).map(\.key), [key(first, home)])
        XCTAssertTrue(subject.windows(ofProfile: UUID()).isEmpty)
        XCTAssertTrue(subject.windows(ofProfile: work)[0] === subject.windows(ofProfile: work)[0])
    }

    func testTabs_ofAWindow_areThoseOfItsProfileAndPrivacy_withLastingAdapters() throws {
        let subject = makeSubject()
        let selected = makeTab(work, in: managers[0], selected: true)
        makeTab(home, in: managers[0])
        let later = makeTab(work, in: managers[0])
        let hidden = makeTab(work, in: managers[0], isPrivate: true)

        let tabs = subject.tabs(in: key(first, work))

        XCTAssertEqual(tabs.map(\.tabUUID), [selected.tabUUID, later.tabUUID])
        XCTAssertTrue(tabs[0] === subject.adapter(for: selected))
        XCTAssertEqual(subject.index(of: subject.adapter(for: later)), 1)
        XCTAssertEqual(subject.window(of: subject.adapter(for: hidden))?.key, key(first, work, isPrivate: true))
        XCTAssertTrue(subject.activeTab(in: key(first, work)) === tabs[0])
        XCTAssertNil(subject.activeTab(in: key(first, work, isPrivate: true)))
        XCTAssertTrue(subject.isSelected(tabs[0]))
        XCTAssertFalse(subject.isSelected(tabs[1]))
        let adapter = try XCTUnwrap(tabs.first)
        XCTAssertEqual(adapter.profileID, work)
        XCTAssertFalse(adapter.isPrivate)
    }

    func testFocusedWindow_isTheActiveWindow_whileItsSelectedTabIsTheProfiles() {
        let subject = makeSubject()
        makeTab(work, in: managers[0], selected: true)
        makeTab(home, in: managers[1], selected: true)
        activeWindow = first

        XCTAssertEqual(subject.focusedWindow(ofProfile: work)?.key, key(first, work))
        XCTAssertNil(subject.focusedWindow(ofProfile: home))
    }

    func testOpenTab_opensAfterTheProfilesTab_andSelectsIt() throws {
        let subject = makeSubject()
        makeTab(home, in: managers[0], selected: true)
        let workTab = makeTab(work, in: managers[0])
        activeWindow = first
        let url = try XCTUnwrap(URL(string: "https://example.org/options"))

        let opened = try subject.openTab(ofProfile: work,
                                         url: url,
                                         in: nil,
                                         after: nil,
                                         selects: true,
                                         allowsPrivate: false)

        XCTAssertEqual(managers[0].addedAfter.map { $0?.tabUUID }, [workTab.tabUUID])
        XCTAssertEqual(managers[0].addedURLs, [url])
        XCTAssertEqual(opened.profileID, work)
        XCTAssertTrue(managers[0].selectedTab === opened.tab)
    }

    func testOpenTab_inAPrivateWindow_onlyForExtensionsThatRunInPrivateTabs() throws {
        let subject = makeSubject()
        let privateTab = makeTab(work, in: managers[0], isPrivate: true, selected: true)
        activeWindow = first

        XCTAssertThrowsError(try subject.openTab(ofProfile: work,
                                                 url: nil,
                                                 in: nil,
                                                 after: nil,
                                                 selects: false,
                                                 allowsPrivate: false)) { error in
            XCTAssertEqual(error as? TotusExtensionTabError, .noWindow)
        }
        let opened = try subject.openTab(ofProfile: work,
                                         url: nil,
                                         in: nil,
                                         after: nil,
                                         selects: false,
                                         allowsPrivate: true)

        XCTAssertTrue(opened.isPrivate)
        XCTAssertEqual(managers[0].addedAfter.map { $0?.tabUUID }, [privateTab.tabUUID])
        XCTAssertTrue(managers[0].selectedTab === privateTab)
    }

    func testOpenTab_withAScriptAddress_isRefused() throws {
        let subject = makeSubject()
        makeTab(work, in: managers[0], selected: true)
        let script = try XCTUnwrap(URL(string: "javascript:alert(1)"))

        XCTAssertThrowsError(try subject.openTab(ofProfile: work,
                                                 url: script,
                                                 in: nil,
                                                 after: nil,
                                                 selects: true,
                                                 allowsPrivate: false)) { error in
            XCTAssertEqual(error as? TotusExtensionTabError, .notAllowed)
        }
        XCTAssertTrue(managers[0].addedAfter.isEmpty)
    }

    func testSelectAndClose_goThroughTheWindowsTabManager() {
        let subject = makeSubject()
        makeTab(work, in: managers[1], selected: true)
        let other = makeTab(work, in: managers[1])
        let adapter = subject.adapter(for: other)

        XCTAssertTrue(subject.select(adapter))
        XCTAssertTrue(subject.close(adapter))

        XCTAssertTrue(managers[1].selectedTab === other)
        XCTAssertEqual(managers[1].removeTabCalledWith, [other.tabUUID])
    }

    func testRemovedTab_getsANewAdapterIfItComesBack() {
        let subject = makeSubject()
        let tab = makeTab(work, in: managers[0], selected: true)
        let adapter = subject.adapter(for: tab)

        subject.tabManager(managers[0], didRemoveTab: tab, isRestoring: false)

        XCTAssertFalse(subject.adapter(for: tab) === adapter)
    }

    func testAdapter_ofATabMovedToAnotherProfile_isNew() {
        let subject = makeSubject()
        let tab = makeTab(work, in: managers[0], selected: true)
        let adapter = subject.adapter(for: tab)

        tab.profileID = home

        XCTAssertFalse(subject.adapter(for: tab) === adapter)
        XCTAssertEqual(subject.adapter(for: tab).profileID, home)
    }

    func testAllowsLoading_onlyWebPagesAndExtensionPages() throws {
        let allowed = ["https://example.org", "http://example.org", "webkit-extension://abc/options.html", "about:blank"]
        let refused = ["javascript:alert(1)", "file:///etc/hosts", "data:text/html,hi", "about:config", "tel:123"]

        for address in allowed {
            XCTAssertTrue(TotusExtensionTab.allowsLoading(try XCTUnwrap(URL(string: address))), address)
        }
        for address in refused {
            XCTAssertFalse(TotusExtensionTab.allowsLoading(try XCTUnwrap(URL(string: address))), address)
        }
    }

    // MARK: - Helpers

    private func makeSubject() -> TotusExtensionTabs {
        TotusExtensionTabs(tabManagers: { [unowned self] in managers },
                           controller: { _ in nil },
                           activeWindow: { [unowned self] in activeWindow })
    }

    @discardableResult
    private func makeTab(_ profileID: UUID,
                         in manager: TotusRecordingTabManager,
                         isPrivate: Bool = false,
                         selected: Bool = false) -> Tab {
        let tab = Tab(profile: profile ?? makeProfile(), isPrivate: isPrivate, windowUUID: manager.windowUUID)
        tab.profileID = profileID
        manager.tabs.append(tab)
        if selected {
            manager.selectedTab = tab
        }
        return tab
    }

    private func key(_ window: WindowUUID, _ profileID: UUID, isPrivate: Bool = false) -> TotusExtensionWindow.Key {
        TotusExtensionWindow.Key(windowUUID: window, profileID: profileID, isPrivate: isPrivate)
    }
}

/// Adds real tabs, after the tab given, in that tab's profile.
final class TotusRecordingTabManager: MockTabManager {
    private(set) var addedAfter: [Tab?] = []
    private(set) var addedURLs: [URL?] = []

    @discardableResult
    override func addTab(_ request: URLRequest?,
                         afterTab: Tab?,
                         zombie: Bool,
                         isPrivate: Bool,
                         groupID: TabGroupID?) -> Tab {
        addedAfter.append(afterTab)
        addedURLs.append(request?.url)
        let tab = Tab(profile: MockProfile.unmanaged(), isPrivate: isPrivate, windowUUID: windowUUID)
        tab.profileID = afterTab?.profileID
        tabs.append(tab)
        return tab
    }
}
