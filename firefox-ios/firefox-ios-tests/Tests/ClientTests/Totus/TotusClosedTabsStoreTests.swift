// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import Storage
import XCTest

@testable import Client

final class TotusClosedTabsStoreTests: XCTestCase {
    private let work = UUID()
    private let home = UUID()
    private var prefs: MockProfilePrefs!

    override func setUp() {
        super.setUp()
        prefs = MockProfilePrefs()
    }

    override func tearDown() {
        prefs = nil
        super.tearDown()
    }

    func testTabs_ofEachProfileAreKeptApart() {
        let store = ClosedTabsStore(prefs: prefs)
        add("a.example", to: store, profileID: work)
        add("b.example", to: store, profileID: nil)
        add("c.example", to: store, profileID: work)

        XCTAssertEqual(hosts(store.tabs(forProfile: work)), ["c.example", "a.example"])
        XCTAssertEqual(hosts(store.tabs(forProfile: nil)), ["b.example"])
        XCTAssertEqual(
            hosts(store.tabs(forProfile: TotusProfile.defaultID)),
            ["b.example"],
            "The default profile's ID and nil are the same profile"
        )
        XCTAssertEqual(hosts(store.tabs(forProfile: home)), [])
    }

    func testAddTab_keepsTenTabsForEachProfile() {
        let store = ClosedTabsStore(prefs: prefs)
        for index in 0..<10 {
            add("home\(index).example", to: store, profileID: nil)
        }
        for index in 0..<12 {
            add("work\(index).example", to: store, profileID: work)
        }

        XCTAssertEqual(store.tabs(forProfile: nil).count, 10, "Another profile's tabs do not push them out")
        XCTAssertEqual(hosts(store.tabs(forProfile: work)), (2..<12).reversed().map { "work\($0).example" })
    }

    func testAddTab_withoutAProfile_isTheDefaultProfiles() {
        let store = ClosedTabsStore(prefs: prefs)
        store.addTab(URL(string: "https://a.example")!, title: "a", lastExecutedTime: 1)

        XCTAssertEqual(hosts(store.tabs(forProfile: nil)), ["a.example"])
        XCTAssertNil(store.tabs.first?.profileID)
    }

    func testTabs_areReadBackWithTheirProfile() {
        let store = ClosedTabsStore(prefs: prefs)
        add("a.example", to: store, profileID: work)
        add("b.example", to: store, profileID: TotusProfile.defaultID)

        let reread = ClosedTabsStore(prefs: prefs)

        XCTAssertEqual(reread.tabs.map(\.profileID), [nil, work], "The default profile's tabs are saved without one")
        XCTAssertEqual(hosts(reread.tabs(forProfile: work)), ["a.example"])
    }

    func testTabs_savedBeforeProfiles_areTheDefaultProfiles() throws {
        let tab = TotusPreProfilesClosedTab(url: URL(string: "https://old.example")!, title: "Old", lastExecutedTime: 5)
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.setClassName(NSStringFromClass(ClosedTab.self), for: TotusPreProfilesClosedTab.self)
        archiver.encode([tab], forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        prefs.setObject(archiver.encodedData, forKey: "recentlyClosedTabs")

        let store = ClosedTabsStore(prefs: prefs)

        XCTAssertEqual(hosts(store.tabs(forProfile: nil)), ["old.example"])
        XCTAssertEqual(store.tabs.first?.title, "Old")
        XCTAssertEqual(store.tabs.first?.lastExecutedTime, 5)
        XCTAssertEqual(store.tabs(forProfile: work).count, 0)
    }

    func testPopFirstTab_takesTheProfilesLatestAndSavesTheRest() {
        let store = ClosedTabsStore(prefs: prefs)
        add("a.example", to: store, profileID: work)
        add("b.example", to: store, profileID: nil)

        XCTAssertEqual(store.popFirstTab(forProfile: work)?.url.host, "a.example")
        XCTAssertNil(store.popFirstTab(forProfile: work))
        XCTAssertEqual(hosts(ClosedTabsStore(prefs: prefs).tabs), ["b.example"])
    }

    func testClearTabs_clearsOnlyTheProfiles() {
        let store = ClosedTabsStore(prefs: prefs)
        add("a.example", to: store, profileID: work)
        add("b.example", to: store, profileID: nil)

        store.clearTabs(forProfile: work)

        XCTAssertEqual(hosts(store.tabs), ["b.example"])
        XCTAssertEqual(hosts(ClosedTabsStore(prefs: prefs).tabs), ["b.example"])
    }

    func testRemoveTabsFromDate_removesOnlyTheProfilesLaterTabs() {
        let store = ClosedTabsStore(prefs: prefs)
        let now = Date.now()
        let twoDaysAgo = Calendar.current.date(byAdding: .day, value: -2, to: Date())!.toTimestamp()
        add("old-work.example", to: store, profileID: work, lastExecutedTime: twoDaysAgo)
        add("new-work.example", to: store, profileID: work, lastExecutedTime: now)
        add("new-home.example", to: store, profileID: nil, lastExecutedTime: now)

        store.removeTabsFromDate(Date.yesterday, forProfile: work)

        XCTAssertEqual(hosts(store.tabs), ["new-home.example", "old-work.example"])
    }

    // MARK: - Helpers

    private func add(_ host: String,
                     to store: ClosedTabsStore,
                     profileID: UUID?,
                     lastExecutedTime: Timestamp = 1) {
        store.addTab(URL(string: "https://\(host)")!,
                     title: host,
                     lastExecutedTime: lastExecutedTime,
                     profileID: profileID)
    }

    private func hosts(_ tabs: [ClosedTab]) -> [String?] {
        tabs.map { $0.url.host }
    }
}

/// A closed tab as the app saved it before profiles, archived under `ClosedTab`'s class name.
@objc(TotusPreProfilesClosedTab)
private final class TotusPreProfilesClosedTab: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }

    let url: URL
    let title: String
    let lastExecutedTime: Timestamp

    init(url: URL, title: String, lastExecutedTime: Timestamp) {
        self.url = url
        self.title = title
        self.lastExecutedTime = lastExecutedTime
    }

    required init?(coder: NSCoder) { nil }

    func encode(with coder: NSCoder) {
        coder.encode(url, forKey: "url")
        coder.encode(title, forKey: "title")
        coder.encode(NSNumber(value: lastExecutedTime), forKey: "lastExecutedTime")
    }
}
