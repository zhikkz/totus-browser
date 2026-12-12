// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Opens sites that use Service Workers, which Totus's web views do not have, in Safari and then in Totus, and
/// prints the text each shows (`TotusSites:` lines) with a screenshot of each, for the compatibility notes. It
/// checks nothing about the sites themselves, which change and can be down.
/// Runs only when CI sets `TOTUS_SITE_CHECKS`, with the app's URL scheme in `TOTUS_URL_SCHEME`.
@MainActor
final class TotusServiceWorkerSitesTests: XCTestCase {
    /// Sites that use a Service Worker for offline use only, and sites that need one for what they do.
    private static let sites = [
        "https://excalidraw.com/",
        "https://squoosh.app/",
        "https://mdn.github.io/dom-examples/service-worker/simple-service-worker/",
        "https://app.element.io/",
        "https://web.telegram.org/k/",
        "https://node.new/",
    ]

    func testOpenSitesThatUseServiceWorkers() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOTUS_SITE_CHECKS"] != nil,
              let scheme = environment["TOTUS_URL_SCHEME"], !scheme.isEmpty
        else {
            throw XCTSkip("TOTUS_SITE_CHECKS or TOTUS_URL_SCHEME is not set")
        }
        executionTimeAllowance = 20 * 60
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let totus = XCUIApplication()
        totus.launchArguments = [
            LaunchArguments.Test,
            LaunchArguments.SkipIntro,
            LaunchArguments.SkipWhatsNew,
            LaunchArguments.SkipETPCoverSheet,
            LaunchArguments.SkipContextualHints,
            LaunchArguments.SkipTermsOfUse,
            LaunchArguments.SkipDefaultBrowserOnboarding,
        ]
        for site in Self.sites {
            let url = try XCTUnwrap(URL(string: site))
            XCUIDevice.shared.system.open(url)
            report(site, in: safari, as: "Safari")
            totus.open(try openURL(scheme: scheme, page: url))
            report(site, in: totus, as: "Totus")
        }
    }

    /// Waits for the page's text, gives its scripts time to run, then prints up to 25 of its texts and keeps a
    /// screenshot.
    private func report(_ site: String, in app: XCUIApplication, as browser: String) {
        let shown = app.webViews.staticTexts.firstMatch.waitForExistence(timeout: 60)
        RunLoop.current.run(until: Date().addingTimeInterval(20))
        var texts: [String] = []
        for text in app.webViews.staticTexts.allElementsBoundByIndex.prefix(80) where texts.count < 25 {
            let label = text.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty && !texts.contains(label) {
                texts.append(String(label.prefix(80)))
            }
        }
        let outcome = shown ? texts.joined(separator: " | ") : "no text after 60 s"
        print("TotusSites: \(browser) \(site): \(outcome)")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "\(browser)-\(URL(string: site)?.host ?? site)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func openURL(scheme: String, page: URL) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open-url"
        components.queryItems = [URLQueryItem(name: "url", value: page.absoluteString)]
        return try XCTUnwrap(components.url)
    }
}
