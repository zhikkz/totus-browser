// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import XCTest

final class TotusSupportUtilsTests: XCTestCase {
    private let helpPage = "https://github.com/zhikkz/totus-browser/blob/HEAD/docs/help.md"

    func testURLForTopic_withSection_opensItsAnchor() {
        XCTAssertEqual(SupportUtils.URLForTopic("tracking-protection-ios")?.absoluteString,
                       "\(helpPage)#tracking-protection-ios")
        XCTAssertEqual(SupportUtils.URLForTopic("private-browsing-ios", useMobilePath: false)?.absoluteString,
                       "\(helpPage)#private-browsing-ios")
    }

    func testURLForTopic_withoutSection_opensTopOfPage() {
        XCTAssertEqual(SupportUtils.URLForTopic("ios-studies")?.absoluteString, helpPage)
        XCTAssertEqual(SupportUtils.URLForTopic("Cheese & Crackers")?.absoluteString, helpPage)
    }

    func testFixedLinks_openTheHelpPage() {
        let links = [
            SupportUtils.URLForPrivateBrowsingLearnMore,
            SupportUtils.URLForGetHelp,
            SupportUtils.URLForPocketLearnMore,
            SupportUtils.URLForTermsOfUse,
            SupportUtils.URLForPrivacyNotice,
            SupportUtils.URLForUpdatedPrivacyNotice,
            SupportUtils.URLForUpdatedPrivacyNoticeDiff,
            SupportUtils.URLForRelayAccountManagement,
            SupportUtils.URLForRelayMaskLearnMoreArticle,
            SupportUtils.URLForConnectionNotSecureLearnMore,
            SupportUtils.URLForPrivacyNotice(source: "modal", campaign: "microsurvey", content: "homepage"),
        ]
        for link in links {
            XCTAssertTrue(link?.absoluteString.hasPrefix(helpPage) == true, "\(String(describing: link))")
        }
        XCTAssertEqual(SupportUtils.URLForPrivateBrowsingLearnMore?.fragment, "private-browsing-ios")
        XCTAssertEqual(SupportUtils.URLForConnectionNotSecureLearnMore?.fragment,
                       "what-does-your-connection-is-not-secure-mean")
    }
}
