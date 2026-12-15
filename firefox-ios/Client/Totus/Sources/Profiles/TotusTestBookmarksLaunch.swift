// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import MozillaAppServices
import Shared
import Storage

/// What the bookmark UI tests start with, with `LaunchArguments.TotusTestBookmarkProfiles`: a bookmark in the
/// default profile's library, of a host no profile has visited, and two profiles, one sharing that library and one
/// with its own. Only the UI test app delegate reads it.
enum TotusTestBookmarksLaunch {
    static let bookmarkURL = "https://bookmark.totus.test/account/12345"
    static let bookmarkTitle = "Totus Test Bookmark"
    static let sharedProfile = TotusProfile(id: UUID(uuidString: "5E7A0C1D-3B42-4F6E-9A15-7C2D8B9E0F11")!,
                                            name: "Shared",
                                            color: .green,
                                            sharesBookmarks: true)
    static let separateProfile = TotusProfile(id: UUID(uuidString: "5E7A0C1D-3B42-4F6E-9A15-7C2D8B9E0F12")!,
                                              name: "Separate",
                                              color: .orange)

    /// Adds the two profiles, unless the list has them, when `arguments` ask for them. Call it before the profile
    /// list is read. Returns whether they asked.
    @discardableResult
    static func addProfiles(arguments: [String], store: TotusProfileStoring) throws -> Bool {
        guard arguments.contains(LaunchArguments.TotusTestBookmarkProfiles) else { return false }
        var list = try store.load()
        for profile in [sharedProfile, separateProfile] where list.profile(withID: profile.id) == nil {
            list.save(profile)
        }
        try store.save(list)
        return true
    }

    /// Turns on the homepage's bookmarks section, which is off by default, so the homepage shows the bookmark.
    static func showBookmarksOnHomepage(in prefs: Prefs) {
        prefs.setBool(true, forKey: PrefsKeys.HomepageSettings.BookmarksSection)
    }

    /// Adds the bookmark to the mobile folder of `places`, unless it is there.
    static func addBookmark(to places: RustPlaces) {
        _ = places.reopenIfClosed()
        places.isBookmarked(url: bookmarkURL).upon { result in
            guard result.successValue == false else { return }
            places.createBookmark(parentGUID: BookmarkRoots.MobileFolderGUID,
                                  url: bookmarkURL,
                                  title: bookmarkTitle,
                                  position: nil)
        }
    }
}
