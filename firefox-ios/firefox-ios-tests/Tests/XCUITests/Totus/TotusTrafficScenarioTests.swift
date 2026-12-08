// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Loads public web pages while CI records the app's network traffic. CI passes the app's URL scheme in
/// `TOTUS_URL_SCHEME`; without it the test is skipped.
@MainActor
final class TotusTrafficScenarioTests: XCTestCase {
    /// Each page, and text that shows once its content has loaded.
    private static let pages = [
        (url: "https://example.com/", text: "Example Domain"),
        (url: "https://www.wikipedia.org/", text: "Wikipedia"),
    ]

    func testBrowsePublicPages() throws {
        guard let scheme = ProcessInfo.processInfo.environment["TOTUS_URL_SCHEME"], !scheme.isEmpty else {
            throw XCTSkip("TOTUS_URL_SCHEME is not set")
        }
        let app = XCUIApplication()
        app.launchArguments = [
            LaunchArguments.Test,
            LaunchArguments.SkipIntro,
            LaunchArguments.SkipWhatsNew,
            LaunchArguments.SkipETPCoverSheet,
            LaunchArguments.SkipContextualHints,
            LaunchArguments.SkipTermsOfUse,
            LaunchArguments.SkipDefaultBrowserOnboarding,
        ]
        for page in Self.pages {
            let link = try Self.openURL(scheme: scheme, page: page.url)
            // Hands the link to the app directly, without the confirmation iOS shows for `simctl openurl`.
            app.open(link)
            let content = app.webViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[c] %@", page.text))
                .firstMatch
            XCTAssertTrue(content.waitForExistence(timeout: 60), "\(page.url) did not show “\(page.text)”")
            // Gives the page's later requests, and anything the app sends after a page load, time to go out.
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Idle on \(page.url)")], timeout: 15)
        }
    }

    private static func openURL(scheme: String, page: String) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open-url"
        components.queryItems = [URLQueryItem(name: "url", value: page)]
        return try XCTUnwrap(components.url)
    }
}
