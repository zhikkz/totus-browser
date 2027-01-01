// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MenuKit
import Shared
import UIKit
import XCTest

@testable import Client

/// Totus shows no entry that needs a Mozilla account, Mozilla's messages (D7) or to be the default browser (D16).
@MainActor
final class TotusHiddenEntriesTests: XCTestCase, StoreTestUtility {
    private var profile: MockProfile!
    var mockStore: MockStoreForMiddleware<AppState>!

    override func setUp() async throws {
        try await super.setUp()
        profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        setupStore()
    }

    override func tearDown() async throws {
        profile = nil
        DependencyHelperMock().reset()
        resetStore()
        try await super.tearDown()
    }

    func testSettings_leaveOutTheDefaultBrowserAndNotifications() {
        let subject = AppSettingsTableViewController(
            with: profile,
            and: MockTabManager(),
            settingsDelegate: MockSettingsDelegate(),
            parentCoordinator: MockSettingsFlowDelegate(),
            gleanUsageReportingMetricsService: MockGleanUsageReportingMetricsService(profile: profile),
            appAuthenticator: MockAppAuthenticator(),
            applicationHelper: MockApplicationHelper()
        )

        let rows = subject.generateSettings().flatMap { $0.children }

        XCTAssertTrue(rows.contains { $0 is ContentBlockerSetting })
        XCTAssertFalse(rows.contains { $0 is DefaultBrowserSetting })
        XCTAssertFalse(rows.contains { $0 is NotificationsSetting })
    }

    func testSearchSettings_addressBarSection_offersOnlyHistoryAndBookmarks() {
        let searchEnginesManager = SearchEnginesManager(prefs: profile.prefs,
                                                        files: profile.files,
                                                        engineProvider: MockSearchEngineProvider())
        let subject = SearchSettingsTableViewController(profile: profile,
                                                        searchEnginesManager: searchEnginesManager,
                                                        featureFlagsProvider: MockNimbusFeatureFlags(),
                                                        userPreferences: MockUserFeaturePreferences(),
                                                        windowUUID: .XCTestDefaultUUID)

        let addressBarSection = subject.numberOfSections(in: subject.tableView) - 1

        XCTAssertEqual(subject.tableView(subject.tableView, numberOfRowsInSection: addressBarSection), 2)
    }

    func testEmptyBookmarks_doNotOfferToSignIn() throws {
        typealias Identifiers = AccessibilityIdentifiers.LibraryPanels.BookmarksPanel
        let subject = BookmarksFolderEmptyStateView()

        subject.configure(isRoot: true, isSignedIn: false)

        let signInButton = try XCTUnwrap(subject.firstDescendant(withIdentifier: Identifiers.emptyStateSignInButton))
        let body = try XCTUnwrap(subject.firstDescendant(withIdentifier: Identifiers.emptyStateBodyLabel) as? UILabel)
        XCTAssertTrue(signInButton.isHidden)
        XCTAssertEqual(body.text, String.Bookmarks.EmptyState.Nested.Body)
    }

    func testMenu_onTheHomepage_doesNotOfferToBecomeTheDefaultBrowser() throws {
        let subject = MainMenuViewController(windowUUID: .XCTestDefaultUUID, profile: profile)
        subject.loadViewIfNeeded()
        let homepage = MenuSection(isHomepage: true, options: [])

        subject.newState(state: MainMenuState(windowUUID: .XCTestDefaultUUID).copy(menuElements: [homepage]))

        let menu = try XCTUnwrap(subject.view.subviews.compactMap { $0 as? MenuMainView }.first)
        XCTAssertFalse(menu.subviews.contains { $0 is HeaderBanner })
    }

    func testOnboarding_hasNoCardsForLaterDays() {
        XCTAssertFalse(IntroScreenManager(prefs: profile.prefs).shouldUseContinuousOnboarding,
                       "Upstream's developer builds ask to allow notifications on day 2 and to sign in on day 7")
    }

    func setupAppState() -> AppState {
        return AppState()
    }
}

private extension UIView {
    func firstDescendant(withIdentifier identifier: String) -> UIView? {
        for subview in subviews {
            if subview.accessibilityIdentifier == identifier { return subview }
            if let match = subview.firstDescendant(withIdentifier: identifier) { return match }
        }
        return nil
    }
}
