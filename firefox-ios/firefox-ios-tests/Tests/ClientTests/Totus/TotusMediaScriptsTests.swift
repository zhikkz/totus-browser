// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusMediaScriptsTests: XCTestCase {
    private static let templates = [
        TotusMediaScripts.pageResource: "const CONFIG = \(TotusMediaScripts.pagePlaceholder);",
        TotusMediaScripts.collectorResource: "const CONFIG = \(TotusMediaScripts.collectorPlaceholder);",
    ]

    func testEventName_isRandomAndSafeInJavaScript() {
        let name = TotusMediaScripts.makeEventName()

        XCTAssertTrue(name.hasPrefix("totus-"))
        XCTAssertEqual(name.count, 38)
        XCTAssertTrue(name.dropFirst(6).allSatisfy { "0123456789abcdef".contains($0) }, name)
        XCTAssertNotEqual(name, TotusMediaScripts.makeEventName())
    }

    func testSources_putTheConfigInPlaceOfThePlaceholders() throws {
        let sources = try makeScripts().makeSources()

        XCTAssertEqual(sources.page, #"const CONFIG = {"event":"totus-e","token":"page/token"};"#)
        XCTAssertEqual(sources.collector,
                       #"const CONFIG = {"event":"totus-e","nativeToken":"native","pageToken":"page/token"};"#)
    }

    func testSources_withoutAPlaceholderOrAResource_areNone() {
        var templates = Self.templates
        templates[TotusMediaScripts.collectorResource] = "const CONFIG = {};"
        let withoutPlaceholder = makeScripts(templates: templates)

        XCTAssertThrowsError(try withoutPlaceholder.makeSources()) {
            XCTAssertEqual($0 as? TotusMediaScriptError,
                           .missingPlaceholder(TotusMediaScripts.collectorPlaceholder))
        }
        XCTAssertTrue(withoutPlaceholder.userScripts().isEmpty)

        templates = Self.templates
        templates[TotusMediaScripts.pageResource] = nil
        let withoutResource = makeScripts(templates: templates)
        XCTAssertThrowsError(try withoutResource.makeSources()) {
            XCTAssertEqual($0 as? TotusMediaScriptError, .missingResource(TotusMediaScripts.pageResource))
        }
        XCTAssertTrue(withoutResource.userScripts().isEmpty)

        let twice = "\(TotusMediaScripts.pagePlaceholder) \(TotusMediaScripts.pagePlaceholder)"
        XCTAssertThrowsError(try TotusMediaScripts.source(template: twice,
                                                          placeholder: TotusMediaScripts.pagePlaceholder,
                                                          config: TotusMediaPageConfig(event: "e", token: "t")))
    }

    func testUserScripts_runAtDocumentStartInEveryFrame() {
        let scripts = makeScripts().userScripts()

        XCTAssertEqual(scripts.count, 2)
        XCTAssertEqual(scripts.map(\.injectionTime), [.atDocumentStart, .atDocumentStart])
        XCTAssertEqual(scripts.map(\.isForMainFrameOnly), [false, false])
        XCTAssertTrue(scripts.first?.source.contains(#""token":"page/token""#) ?? false)
        XCTAssertTrue(scripts.last?.source.contains(#""nativeToken":"native""#) ?? false)
    }

    func testInject_onlyWhileTheFeatureIsOn() {
        let prefs = MockProfilePrefs()
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .mediaSniffing))
        let scripts = makeScripts(prefs: prefs)
        let webView = WKWebView()

        XCTAssertTrue(TotusFeatureFlags(prefs: nil).isEnabled(.mediaSniffing), "On by default")
        scripts.injectIfNeeded(into: webView)
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)

        prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .mediaSniffing))
        scripts.injectIfNeeded(into: webView)
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, 2)
    }

    func testBundledScripts_build() throws {
        let scripts = TotusMediaScripts()

        let sources = try scripts.makeSources()

        XCTAssertFalse(sources.page.contains(TotusMediaScripts.pagePlaceholder))
        XCTAssertFalse(sources.collector.contains(TotusMediaScripts.collectorPlaceholder))
        XCTAssertTrue(sources.page.contains(scripts.pageToken))
        XCTAssertTrue(sources.collector.contains(scripts.nativeToken))
        XCTAssertFalse(sources.page.contains(scripts.nativeToken), "The page's world never gets the native token")
    }

    // MARK: - Helpers

    private func makeScripts(templates: [String: String]? = nil, prefs: Prefs? = nil) -> TotusMediaScripts {
        let templates = templates ?? Self.templates
        return TotusMediaScripts(eventName: "totus-e",
                                 pageToken: "page/token",
                                 nativeToken: "native",
                                 prefs: prefs,
                                 logger: MockLogger()) { templates[$0] }
    }
}
