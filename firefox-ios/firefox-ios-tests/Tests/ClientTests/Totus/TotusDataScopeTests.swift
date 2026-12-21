// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusDataScopeTests: XCTestCase {
    private let work = TotusProfile(name: "Work", color: .blue)
    private let travel = TotusProfile(name: "Travel", color: .green)
    private var profiles: [TotusProfile] { [TotusProfile.makeDefault(), work, travel] }

    func testOnly_treatsTheDefaultProfilesIDAsNil() {
        XCTAssertEqual(TotusDataScope.only(TotusProfile.defaultID), .profile(nil))
        XCTAssertEqual(TotusDataScope.only(nil), .profile(nil))
        XCTAssertEqual(TotusDataScope.only(work.id), .profile(work.id))
    }

    func testProfiles_ofEachScope() {
        XCTAssertEqual(TotusDataScope.only(nil).profiles(in: profiles).map(\.id), [TotusProfile.defaultID])
        XCTAssertEqual(TotusDataScope.only(work.id).profiles(in: profiles).map(\.id), [work.id])
        XCTAssertEqual(TotusDataScope.allProfiles.profiles(in: profiles).map(\.id),
                       [TotusProfile.defaultID, work.id, travel.id])
        XCTAssertEqual(TotusDataScope.only(UUID()).profiles(in: profiles), [], "A removed profile clears nothing")
    }

    func testTitleAndNames_useTheProfilesNames() {
        XCTAssertEqual(TotusDataScope.only(work.id).title(in: profiles), "Work")
        XCTAssertEqual(TotusDataScope.only(nil).title(in: profiles), TotusStrings.Profiles.defaultName)
        XCTAssertEqual(TotusDataScope.allProfiles.title(in: profiles), TotusStrings.DataManagement.allProfiles)
        XCTAssertEqual(TotusDataScope.only(travel.id).profileNames(in: profiles), "Travel")
        let names = TotusDataScope.allProfiles.profileNames(in: profiles)
        for name in [TotusStrings.Profiles.defaultName, "Work", "Travel"] {
            XCTAssertTrue(names.contains(name), names)
        }
    }

    func testIsShared_onlyForDataEveryProfileShares() {
        XCTAssertTrue(TotusScopedClearables.isShared(DownloadedFilesClearable()))
        XCTAssertTrue(TotusScopedClearables.isShared(TrackingProtectionClearable()))
        XCTAssertTrue(TotusScopedClearables.isShared(SpotlightClearable()))
        XCTAssertFalse(TotusScopedClearables.isShared(CacheClearable()))
        XCTAssertFalse(TotusScopedClearables.isShared(CookiesClearable()))
        XCTAssertFalse(TotusScopedClearables.isShared(SiteDataClearable()))
        let history = HistoryClearable(profile: makeProfile(), tabManager: MockTabManager())
        XCTAssertFalse(TotusScopedClearables.isShared(history))
    }

    func testClearables_makeOnePerProfileForProfileData() {
        let profile = makeProfile()
        let tabManager = MockTabManager()
        let dataStores = TotusWebsiteDataStores(makePersistentStore: { _ in .nonPersistent() },
                                                makeDefaultStore: { .nonPersistent() },
                                                removePersistentStore: { _ in })
        let profileIDs: [UUID?] = [nil, work.id]
        func clearables(doing clearable: Clearable) -> [Clearable] {
            TotusScopedClearables.clearables(doing: clearable,
                                             forProfiles: profileIDs,
                                             profile: profile,
                                             tabManager: tabManager,
                                             dataStores: dataStores)
        }

        let history = clearables(doing: HistoryClearable(profile: profile, tabManager: tabManager))
        XCTAssertEqual(history.compactMap { ($0 as? HistoryClearable)?.totusProfileID }, [work.id])
        XCTAssertEqual(history.count, 2)
        XCTAssertNil((history.first as? HistoryClearable)?.totusProfileID)
        let caches = clearables(doing: CacheClearable()).compactMap { $0 as? CacheClearable }
        XCTAssertEqual(caches.map(\.totusProfileID), [nil, work.id])
        XCTAssertEqual(clearables(doing: CookiesClearable()).filter { $0 is CookiesClearable }.count, 2)
        XCTAssertEqual(clearables(doing: SiteDataClearable()).filter { $0 is SiteDataClearable }.count, 2)

        let downloads = DownloadedFilesClearable()
        let shared = clearables(doing: downloads)
        XCTAssertEqual(shared.count, 1)
        XCTAssertTrue((shared.first as? DownloadedFilesClearable) === downloads)
    }

    func testCookiesClearable_forAProfile_clearsOnlyItsStore() async {
        // WebKit's network process has taken up to 968 s on CI for these cookie calls; see PLAN §5.
        executionTimeAllowance = 1800
        let workStore = WKWebsiteDataStore.nonPersistent()
        let defaultStore = WKWebsiteDataStore.nonPersistent()
        let dataStores = TotusWebsiteDataStores(makePersistentStore: { _ in workStore },
                                                makeDefaultStore: { defaultStore },
                                                removePersistentStore: { _ in })
        let cookie = HTTPCookie(properties: [.domain: "example.com", .path: "/", .name: "a", .value: "1"])!
        await workStore.httpCookieStore.setCookie(cookie)
        TotusTestTimeline.step("set the cookie in the work store")
        await defaultStore.httpCookieStore.setCookie(cookie)
        TotusTestTimeline.step("set the cookie in the default store")

        let cookiesClearable = TotusScopedClearables.clearables(doing: CookiesClearable(),
                                                                forProfiles: [work.id],
                                                                profile: makeProfile(),
                                                                tabManager: MockTabManager(),
                                                                dataStores: dataStores)
        await cookiesClearable.first?.clear(forDomain: "example.com")
        TotusTestTimeline.step("cleared the work profile's cookies")

        let workCookies = await workStore.httpCookieStore.allCookies()
        TotusTestTimeline.step("read the work store's cookies")
        let defaultCookies = await defaultStore.httpCookieStore.allCookies()
        TotusTestTimeline.step("read the default store's cookies")
        XCTAssertEqual(workCookies.count, 0)
        XCTAssertEqual(defaultCookies.map(\.name), ["a"])
    }
}
