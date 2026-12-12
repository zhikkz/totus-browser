// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import XCTest

@testable import Client

final class TotusTestBookmarksLaunchTests: XCTestCase {
    func testAddProfiles_addsASharingAndASeparateProfileOnce() throws {
        let store = TotusMemoryProfileStore()
        let arguments = ["-Other", LaunchArguments.TotusTestBookmarkProfiles]

        XCTAssertTrue(try TotusTestBookmarksLaunch.addProfiles(arguments: arguments, store: store))
        XCTAssertTrue(try TotusTestBookmarksLaunch.addProfiles(arguments: arguments, store: store))

        XCTAssertEqual(store.list.profiles.map(\.name), ["", "Shared", "Separate"])
        XCTAssertEqual(store.list.profiles.map(\.sharesBookmarks), [false, true, false])
    }

    func testAddProfiles_withoutTheArgument_changesNothing() throws {
        let store = TotusMemoryProfileStore()

        XCTAssertFalse(try TotusTestBookmarksLaunch.addProfiles(arguments: ["-Other"], store: store))

        XCTAssertEqual(store.list.profiles.map(\.id), [TotusProfile.defaultID])
    }

    func testShowBookmarksOnHomepage_turnsTheHomepageSectionOn() {
        let prefs = MockProfilePrefs()

        TotusTestBookmarksLaunch.showBookmarksOnHomepage(in: prefs)

        XCTAssertEqual(prefs.boolForKey(PrefsKeys.HomepageSettings.BookmarksSection), true)
    }

    func testBookmark_isOfAHostOnlyTheTestNetworkKnows() throws {
        let url = try XCTUnwrap(URL(string: TotusTestBookmarksLaunch.bookmarkURL))
        XCTAssertTrue(url.host?.hasSuffix(".totus.test") ?? false)
    }
}
