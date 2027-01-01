// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import Storage
import UIKit
import XCTest

@testable import Client

/// The home page's shortcuts: a Google tile without the codes of Mozilla's agreement with Google (D48), and no presets
/// (D49).
@MainActor
final class TotusTopSitesTests: XCTestCase {
    private var profile: MockProfile!

    override func setUp() async throws {
        try await super.setUp()
        profile = makeProfile()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
    }

    override func tearDown() async throws {
        profile = nil
        DependencyHelperMock().reset()
        try await super.tearDown()
    }

    func testDefaultTopSites_areEmpty() {
        let subject = TopSitesProviderImplementation(placesFetcher: profile.places,
                                                     pinnedSiteFetcher: profile.pinnedSites,
                                                     prefs: profile.prefs)

        XCTAssertEqual(subject.defaultTopSites(profile.prefs).map(\.url), [])
    }

    func testGoogleTile_opensGoogleWithoutPartnerCodes() throws {
        let engines = TotusSearchEngineProvider(localeProvider: MockLocaleProvider(regionCode: "US"),
                                                iconRenderer: { _ in UIImage() }).bundledEngines()
        XCTAssertTrue(engines.contains { $0.isGoogleEngine })
        let subject = TopSitesManager(
            profile: profile,
            unifiedAdsProvider: MockUnifiedAdsProvider(result: .success([])),
            googleTopSiteManager: GoogleTopSiteManager(prefs: profile.prefs),
            topSiteHistoryManager: MockTopSiteHistoryManager(sites: []),
            searchEnginesManager: MockSearchEnginesManager(searchEngines: engines),
            notification: MockNotificationCenter()
        )

        let tile = try XCTUnwrap(subject.recalculateTopSites(otherSites: [], sponsoredSites: []).first,
                                 "No Google tile; is the simulator's region one that hides it?")

        XCTAssertEqual(tile.site.url, "https://www.google.com/webhp")
        XCTAssertTrue(tile.isGooglePinnedTile)
        XCTAssertTrue(tile.isGoogleURL)
    }

    func testIsGoogleTopSiteURL_otherGooglePages_areNotTheTile() {
        XCTAssertFalse(GoogleTopSiteManager.isGoogleTopSiteURL("https://www.google.com/"))
        XCTAssertFalse(GoogleTopSiteManager.isGoogleTopSiteURL("https://www.google.com/webhp?hl=en"))
    }
}
