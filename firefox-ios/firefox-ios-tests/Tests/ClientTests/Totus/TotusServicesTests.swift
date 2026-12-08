// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import MozillaAppServices
import Shared
import XCTest

@testable import Client

final class TotusServicesTests: XCTestCase {
    func testMerino_neverFetchesStories() async {
        let fetcher = RecordingFeedFetcher()
        let subject = MerinoProvider(prefs: MockProfilePrefs(), cache: EmptyRecommendationsCache(), fetcher: fetcher)

        do {
            _ = try await subject.fetchContent()
            XCTFail("Stories should not load")
        } catch {
            XCTAssertEqual(fetcher.callCount, 0)
        }
    }

    func testRemoteSettings_noCollectionGetsAClient() {
        let collections: [ASRemoteSettingsCollection] = [
            .searchEngineIcons,
            .summarizerModelsConfig,
            .translationsModels,
            .translationsWasm,
            .trackingProtectionLists,
        ]
        for collection in collections {
            XCTAssertNil(collection.makeClient(), collection.rawValue)
        }
    }

    func testBreachAlerts_fetchEtag_completesWithoutRequest() {
        let expectation = expectation(description: "etag")
        BreachAlertsClient().fetchEtag(endpoint: .breachedAccounts, profile: makeProfile()) { etag in
            XCTAssertNil(etag)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 0)
    }

    func testBreachAlerts_fetchData_failsWithoutRequest() {
        let expectation = expectation(description: "data")
        BreachAlertsClient().fetchData(endpoint: .breachedAccounts, profile: makeProfile()) { result in
            XCTAssertTrue(result.isFailure)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 0)
    }

    @MainActor
    func testShareSheet_hasNoSendToDevice() throws {
        let webURL = try XCTUnwrap(URL(string: "https://example.com/"))
        let fileURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("page.pdf")
        let shareTypes: [ShareType] = [.site(url: webURL), .file(url: fileURL, remoteURL: webURL)]

        for shareType in shareTypes {
            XCTAssertTrue(ShareManager.getApplicationActivities(forShareType: shareType).isEmpty)
        }
    }
}

private final class RecordingFeedFetcher: MerinoFeedFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var callCount: Int {
        lock.withLock { calls }
    }

    func fetch(itemCount: Int,
               locale: CuratedRecommendationLocale,
               region: String?,
               userAgent: String) async -> CuratedRecommendationsResponse? {
        lock.withLock { calls += 1 }
        return nil
    }
}

private final class EmptyRecommendationsCache: CuratedRecommendationsCacheProtocol {
    func save(_ response: CuratedRecommendationsResponse) {}
    func loadResponse() -> CuratedRecommendationsResponse? { nil }
    func lastUpdatedDate() -> Date? { nil }
    func clearCache() {}
}
