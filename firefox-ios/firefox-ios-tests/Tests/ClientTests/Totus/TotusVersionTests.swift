// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

final class TotusVersionTests: XCTestCase {
    func testAppVersion_isTotusSemanticVersion() {
        XCTAssertNotNil(AppInfo.appVersion.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression),
                        AppInfo.appVersion)
        XCTAssertNotNil(AppInfo.buildNumber.range(of: #"^\d+$"#, options: .regularExpression), AppInfo.buildNumber)
    }

    func testUpstreamVersion_isTheUpstreamBaseline() throws {
        let upstream = AppInfo.upstreamVersion
        XCTAssertNotEqual(upstream, AppInfo.appVersion)
        let major = try XCTUnwrap(upstream.split(separator: ".").first.flatMap { Int($0) }, upstream)
        XCTAssertGreaterThanOrEqual(major, 163)
    }

    func testRecordedNimbusContext_targetsTheUpstreamVersion() {
        let context = RecordedNimbusContext(
            isFirstRun: false,
            isDefaultBrowser: false,
            isBottomToolbarUser: false,
            hasEnabledTipsNotifications: false,
            hasAcceptedTermsOfUse: false,
            userDisabledAi: false,
            isAppleIntelligenceAvailable: false,
            cannotUseAppleIntelligence: false
        )
        XCTAssertEqual(context.appVersion, AppInfo.upstreamVersion)
    }

    func testTotusStrings_haveEnglishAndSimplifiedChinese() throws {
        for (localization, expected) in [("en", "upstream %@"), ("zh-CN", "上游版本 %@")] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: TotusStrings.table,
                                                      ofType: "strings",
                                                      inDirectory: nil,
                                                      forLocalization: localization),
                                     localization)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
            XCTAssertEqual(table["Settings.Version.Upstream"], expected)
        }
    }
}
