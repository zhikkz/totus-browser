// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import XCTest

final class TotusSupportUtilsTests: XCTestCase {
    private let helpPage = "https://github.com/zhikkz/totus-browser/blob/HEAD/docs/help.md"

    func testURLForTopic_withSection_opensTotusAnchor() {
        XCTAssertEqual(SupportUtils.URLForTopic("tracking-protection-ios")?.absoluteString,
                       "\(helpPage)#tracking-protection")
        XCTAssertEqual(SupportUtils.URLForTopic("block-ads-firefox-ios")?.absoluteString, "\(helpPage)#block-ads")
        XCTAssertEqual(SupportUtils.URLForTopic("private-browsing-ios", useMobilePath: false)?.absoluteString,
                       "\(helpPage)#private-browsing")
        XCTAssertEqual(SupportUtils.URLForTopic("set-passcode-and-touch-id-firefox")?.fragment, "passwords")
        XCTAssertEqual(SupportUtils.URLForTopic("ios-ai-controls")?.fragment, "ai-features")
        XCTAssertEqual(SupportUtils.URLForTopic("summarize-pages-ios")?.fragment, "ai-features")
    }

    func testURLForTopic_withoutSection_opensTopOfPage() {
        XCTAssertEqual(SupportUtils.topics["ios-studies"], .top)
        XCTAssertEqual(SupportUtils.URLForTopic("ios-studies")?.absoluteString, helpPage)
        XCTAssertEqual(SupportUtils.URLForTopic("Cheese & Crackers")?.absoluteString, helpPage)
    }

    func testTopics_noAnchorOrLinkNamesTheBrand() {
        XCTAssertFalse(SupportUtils.topics.isEmpty)
        for (topic, section) in SupportUtils.topics {
            let url = SupportUtils.URLForTopic(topic)?.absoluteString ?? ""
            XCTAssertTrue(url.hasPrefix(helpPage), topic)
            if case .anchor(let anchor) = section {
                XCTAssertEqual(URL(string: url)?.fragment, anchor, topic)
                XCTAssertFalse(anchor.isEmpty, topic)
            } else {
                XCTAssertNil(URL(string: url)?.fragment, topic)
            }
            for brand in ["firefox", "mozilla"] {
                XCTAssertFalse(url.lowercased().contains(brand), "\(topic) opens \(url)")
            }
        }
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
        XCTAssertEqual(SupportUtils.URLForPrivateBrowsingLearnMore?.fragment, "private-browsing")
        XCTAssertEqual(SupportUtils.URLForConnectionNotSecureLearnMore?.fragment, "connection-not-secure")
    }
}
