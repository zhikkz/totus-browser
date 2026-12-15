// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import SiteImageView

extension Tab {
    /// The profile the tab's site images are fetched and kept for.
    var totusImageScope: SiteImageScope {
        SiteImageScope(profileID: profileID, isPrivate: isPrivate)
    }
}

extension TotusProfileManager {
    /// The profile the site images of a window's UI are fetched and kept for when they belong to no tab (its
    /// history, bookmarks and top sites): the window's current profile, as for its new tabs.
    func imageScope(in window: WindowUUID, isPrivate: Bool = false) -> SiteImageScope {
        SiteImageScope(profileID: currentProfileID(in: window), isPrivate: isPrivate)
    }

    /// The window's scope for the images of bookmarks and pinned sites, which the profile may never have been to:
    /// they come from its caches, or from the site's root page once its history has the site's host.
    func bookmarkImageScope(in window: WindowUUID, isPrivate: Bool = false) -> SiteImageScope {
        imageScope(in: window, isPrivate: isPrivate).forSitesNotVisited
    }

    /// The profile of the tab selected in a window, for its UI about that tab; the window's without one.
    func selectedTabImageScope(in window: WindowUUID) -> SiteImageScope {
        let windowManager: WindowManager = AppContainer.shared.resolve()
        return windowManager.tabManager(for: window)?.selectedTab?.totusImageScope ?? imageScope(in: window)
    }
}

/// Whether each profile's history has a host, for the favicons of bookmarks and pinned sites.
struct TotusProfileVisitedHosts: TotusVisitedHosts {
    let profile: Profile
    var databases: TotusProfilePlaces = .shared

    static func register(for profile: Profile, stores: TotusSiteImageStores = .shared) {
        stores.setVisitedHosts(TotusProfileVisitedHosts(profile: profile))
    }

    func hasVisited(host: String, inProfile profileID: UUID?) async -> Bool {
        let history = profile.totusHistory(forProfile: profileID, databases: databases)
        return await withCheckedContinuation { continuation in
            history.hasVisits(toHost: host).upon { continuation.resume(returning: $0.successValue ?? false) }
        }
    }
}
