// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import XCTest

@testable import Client

final class TotusSearchEngineProviderTests: XCTestCase {
    func testBundledEngines_outsideChina_defaultIsGoogle() {
        let subject = createSubject(region: "US")
        XCTAssertEqual(subject.bundledEngines().map(\.engineID), ["google", "bing", "ddg", "baidu"])
    }

    func testBundledEngines_inChina_defaultIsBaidu() {
        let subject = createSubject(region: "CN")
        XCTAssertEqual(subject.bundledEngines().map(\.engineID), ["baidu", "bing", "ddg", "google"])
    }

    func testEnginesForRegion_ignoresCase() {
        XCTAssertEqual(TotusBundledSearchEngine.engines(forRegion: "cn").first, .baidu)
    }

    func testBundledEngines_areNotCustomAndHaveNoPartnerCodes() {
        for engine in createSubject(region: "US").bundledEngines() {
            XCTAssertFalse(engine.isCustomEngine, engine.engineID)
            XCTAssertNil(engine.telemetrySuffix, engine.engineID)
            XCTAssertNil(engine.partners, engine.engineID)
        }
    }

    func testBundledEngines_buildHTTPSSearchAndSuggestURLs() throws {
        for engine in createSubject(region: "US").bundledEngines() {
            let searchURL = try XCTUnwrap(engine.searchURLForQuery("totus test"), engine.engineID)
            XCTAssertEqual(searchURL.scheme, "https", engine.engineID)
            XCTAssertTrue(searchURL.absoluteString.contains("totus"), searchURL.absoluteString)

            let suggestURL = try XCTUnwrap(engine.suggestURLForQuery("totus"), engine.engineID)
            XCTAssertEqual(suggestURL.scheme, "https", engine.engineID)
        }
    }

    func testBundledEngines_neverPointAtMozilla() {
        for engine in TotusBundledSearchEngine.engines(forRegion: "US") {
            for template in [engine.searchTemplate, engine.suggestTemplate].compactMap({ $0 }) {
                let host = URL(string: template.replacingOccurrences(of: "{searchTerms}", with: "q"))?.host ?? ""
                XCTAssertFalse(host.isEmpty, template)
                XCTAssertFalse(host.contains("mozilla"), template)
                XCTAssertFalse(host.contains("firefox"), template)
            }
        }
    }

    func testRenderIcon_usesPreferredIconSize() {
        let image = TotusSearchEngineProvider.renderIcon(for: .google)
        let side = CGFloat(OpenSearchEngine.UX.preferredIconSize)
        XCTAssertEqual(image.size, CGSize(width: side, height: side))
    }

    func testOrder_followsSavedIdentifiers() {
        let engines = makeEngines(["a", "b", "c", "d"])
        let ordered = TotusSearchEngineProvider.order(engines, by: ["c", "a"])
        XCTAssertEqual(ordered.map(\.engineID), ["c", "a", "b", "d"])
    }

    func testOrder_ignoresUnknownIdentifiers() {
        let engines = makeEngines(["a", "b", "c"])
        let ordered = TotusSearchEngineProvider.order(engines, by: ["x", "b"])
        XCTAssertEqual(ordered.map(\.engineID), ["b", "a", "c"])
    }

    func testOrder_keepsOrderWithoutIdentifiers() {
        let engines = makeEngines(["a", "b"])
        XCTAssertEqual(TotusSearchEngineProvider.order(engines, by: nil).map(\.engineID), ["a", "b"])
        XCTAssertEqual(TotusSearchEngineProvider.order(engines, by: []).map(\.engineID), ["a", "b"])
    }

    func testGetOrderedEngines_withoutPrefs_putsCustomEnginesFirst() {
        let custom = makeEngines(["custom"], isCustom: true)
        let result = getOrderedEngines(customEngines: custom, identifiers: nil, region: "US")
        XCTAssertEqual(result.map(\.engineID), ["custom", "google", "bing", "ddg", "baidu"])
    }

    func testGetOrderedEngines_appliesSavedOrder() {
        let result = getOrderedEngines(customEngines: [], identifiers: ["ddg", "baidu"], region: "US")
        XCTAssertEqual(result.map(\.engineID), ["ddg", "baidu", "google", "bing"])
    }

    // MARK: - Helpers

    private func createSubject(region: String) -> TotusSearchEngineProvider {
        return TotusSearchEngineProvider(localeProvider: MockLocaleProvider(regionCode: region),
                                         iconRenderer: { _ in UIImage() })
    }

    private func makeEngines(_ ids: [String], isCustom: Bool = false) -> [OpenSearchEngine] {
        return ids.map {
            OpenSearchEngine(engineID: $0,
                             shortName: $0,
                             telemetrySuffix: nil,
                             image: UIImage(),
                             searchTemplate: "https://example.com/\($0)?q={searchTerms}",
                             suggestTemplate: nil,
                             isCustomEngine: isCustom)
        }
    }

    private func getOrderedEngines(customEngines: [OpenSearchEngine],
                                   identifiers: [String]?,
                                   region: String) -> [OpenSearchEngine] {
        let prefs = SearchEnginePrefs(engineIdentifiers: identifiers, disabledEngines: nil, version: .v2)
        let expectation = expectation(description: "engines")
        nonisolated(unsafe) var result: [OpenSearchEngine] = []
        createSubject(region: region).getOrderedEngines(customEngines: customEngines,
                                                        engineOrderingPrefs: prefs,
                                                        prefsMigrator: PassthroughPrefsMigrator()) { _, engines in
            result = engines
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)
        return result
    }
}

private struct PassthroughPrefsMigrator: SearchEnginePreferencesMigrator {
    func migratePrefsIfNeeded(_ prefs: SearchEnginePrefs,
                              to expectedVersion: SearchEngineOrderingPrefsVersion,
                              availableEngines: [OpenSearchEngine]) -> SearchEnginePrefs {
        return prefs
    }
}
