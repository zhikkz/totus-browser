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

    /// Upstream support topics that have a section in the help page. Each section starts with an explicit anchor
    /// named after the topic; any other topic opens the top of the page.
    public static let topicsWithSection: Set<String> = [
        "block-ads-firefox-ios",
        "manage-saved-passwords-firefox-ios",
        "private-browsing-ios",
        "set-passcode-and-touch-id-firefox",
        "tracking-protection-ios",
        "what-does-your-connection-is-not-secure-mean",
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
        guard topicsWithSection.contains(topic) else { return helpPageURL }
        return URL(string: "\(helpPage)#\(topic)")
    }

    public static func URLForPrivacyNotice(source: String, campaign: String, content: String?) -> URL? {
        return helpPageURL
    }

    private static var helpPageURL: URL? {
        return URL(string: helpPage)
    }
}
#endif
