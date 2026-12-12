// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation

/// Help links. Totus explains its features in `docs/help.md` in its repository, so every link that upstream
/// points at Mozilla's support site or legal pages opens that page instead. The upstream `SupportUtils` is compiled
/// out, so a link that upstream adds later fails to build until it is mapped here.
public enum SupportUtils {
    public static let helpPage = "https://github.com/zhikkz/totus-browser/blob/HEAD/docs/help.md"

    /// Where a help link opens in the help page.
    public enum HelpPageSection: Equatable, Sendable {
        /// The section that starts with this explicit anchor. Totus names its anchors itself, without
        /// upstream's product names.
        case anchor(String)
        /// The top of the page, for topics the help page has no section on.
        case top
    }

    /// Every upstream support topic the app links to, and where it opens. A topic missing here opens the top
    /// of the page too, but `scripts/totus/ci/help_links.py` fails CI until each topic in the code is listed.
    public static let topics: [String: HelpPageSection] = [
        "block-ads-firefox-ios": .anchor("block-ads"),
        "ios-ai-controls": .anchor("ai-features"),
        "manage-saved-passwords-firefox-ios": .anchor("passwords"),
        "private-browsing-ios": .anchor("private-browsing"),
        "set-passcode-and-touch-id-firefox": .anchor("passwords"),
        "summarize-pages-ios": .anchor("ai-features"),
        "tracking-protection-ios": .anchor("tracking-protection"),
        "what-does-your-connection-is-not-secure-mean": .anchor("connection-not-secure"),
        "firefox-terms-of-use-faq": .top,
        "ios-crash-reports": .top,
        "ios-studies": .top,
        "mobile-ios-vpn": .top,
        "mobile-technical-and-interaction-data": .top,
        "quick-answers-mobile": .top,
        "remote-improvements": .top,
        "report-broken-site": .top,
        "search-suggestions-firefox": .top,
        "sponsor-privacy": .top,
        "sync-status-ios": .top,
        "usage-ping-settings-mobile": .top,
    ]

    public static var URLForPrivateBrowsingLearnMore: URL? {
        return URLForTopic("private-browsing-ios")
    }

    public static var URLForGetHelp: URL? {
        return helpPageURL
    }

    public static var URLForPocketLearnMore: URL? {
        return helpPageURL
    }

    public static var URLForTermsOfUse: URL? {
        return helpPageURL
    }

    public static var URLForPrivacyNotice: URL? {
        return helpPageURL
    }

    public static var URLForUpdatedPrivacyNotice: URL? {
        return helpPageURL
    }

    public static var URLForUpdatedPrivacyNoticeDiff: URL? {
        return helpPageURL
    }

    public static var URLForRelayAccountManagement: URL? {
        return helpPageURL
    }

    public static var URLForRelayMaskLearnMoreArticle: URL? {
        return helpPageURL
    }

    public static var URLForConnectionNotSecureLearnMore: URL? {
        return URLForTopic("what-does-your-connection-is-not-secure-mean")
    }

    /// The help page section for an upstream support topic, or the top of the page when it has no section.
    /// `useMobilePath` is kept for upstream callers and has no effect.
    public static func URLForTopic(_ topic: String, useMobilePath: Bool = true) -> URL? {
        guard case .anchor(let anchor) = topics[topic] else { return helpPageURL }
        return URL(string: "\(helpPage)#\(anchor)")
    }

    public static func URLForPrivacyNotice(source: String, campaign: String, content: String?) -> URL? {
        return helpPageURL
    }

    private static var helpPageURL: URL? {
        return URL(string: helpPage)
    }
}
#endif
