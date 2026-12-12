// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Redux
import Storage

@MainActor
final class BookmarksMiddleware {
    private let bookmarksHandler: BookmarksHandler
    private let bookmarkItemsLimit: UInt = 8
#if TOTUS
    private let totusProfile: Profile
#endif

    init(profile: Profile = AppContainer.shared.resolve()) {
        self.bookmarksHandler = profile.places
#if TOTUS
        self.totusProfile = profile
#endif
    }

    lazy var bookmarksProvider: Middleware<AppState> = (legacyProvider, modernProvider)

    lazy var modernProvider: MiddlewareClosure<AppState> = { [self] state, action, windowUUID in
        // Does not test any modern actions
    }

    lazy var legacyProvider: LegacyMiddlewareClosure<AppState> = { [self] state, action in
        let windowUUID = action.windowUUID

        switch action.actionType {
        case HomepageActionType.initialize, HomepageMiddlewareActionType.bookmarksUpdated:
            self.handleInitializeBookmarksAction(windowUUID: windowUUID)
        default:
           break
        }
    }

    private func handleInitializeBookmarksAction(windowUUID: WindowUUID) {
#if TOTUS
        // TOTUS: the recent bookmarks of the bookmarks the window's profile uses.
        let bookmarksHandler: BookmarksHandler = TotusWindowBookmarks(profile: totusProfile, window: windowUUID)
#endif
        bookmarksHandler.getRecentBookmarks(limit: bookmarkItemsLimit) { bookmarks in
            ensureMainThread {
                let bookmarks = bookmarks.map {
                    BookmarkConfiguration(
                        site: Site.createBasicSite(
                            url: $0.url,
                            title: $0.title,
                            isBookmarked: true
                        )
                    )
                }

                let newAction = BookmarksAction(
                    bookmarks: bookmarks,
                    windowUUID: windowUUID,
                    actionType: BookmarksMiddlewareActionType.initialize
                )
                store.dispatch(newAction)
            }
        }
    }
}
