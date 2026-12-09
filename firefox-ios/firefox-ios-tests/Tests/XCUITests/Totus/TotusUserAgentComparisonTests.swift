// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Opens the page of CI's User-Agent echo server in Safari twice (a freshly erased iPad's Safari can send another
/// string on its first load) and in Totus, then switches Totus to the other site mode (desktop on iPhone, mobile on
/// iPad) once the page has stopped reloading. The server records every visit; `ua_compare.py` checks them afterwards.
/// CI passes the server in `TOTUS_UA_SERVER`, the device kind (`iphone` or `ipad`) in `TOTUS_UA_DEVICE` and the
/// app's URL scheme in `TOTUS_URL_SCHEME`; without them the test is skipped.
@MainActor
final class TotusUserAgentComparisonTests: XCTestCase {
    private var server = ""

    func testOpenTheUserAgentPageInSafariAndTotus() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["TOTUS_UA_SERVER"], !server.isEmpty,
              let device = environment["TOTUS_UA_DEVICE"], !device.isEmpty,
              let scheme = environment["TOTUS_URL_SCHEME"], !scheme.isEmpty
        else {
            throw XCTSkip("TOTUS_UA_SERVER, TOTUS_UA_DEVICE or TOTUS_URL_SCHEME is not set")
        }
        self.server = server

        let safariLabel = "\(device)-safari"
        XCUIDevice.shared.system.open(try page(safariLabel))
        try waitForVisits(safariLabel, count: 1)
        let safariLoads = try settledVisits(safariLabel)
        XCUIDevice.shared.system.open(try page(safariLabel))
        try waitForVisits(safariLabel, count: safariLoads + 1)

        let totusLabel = "\(device)-totus"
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
        app.open(try openURL(scheme: scheme, page: page(totusLabel)))
        try waitForVisits(totusLabel, count: 1)
        let loaded = try settledVisits(totusLabel)

        toggleDesktopSite(app)
        try waitForVisits(totusLabel, count: loaded + 1)
    }

    /// Switches between the desktop and the mobile site from the main menu, or from the Reload button's menu where
    /// the main menu has no such item.
    private func toggleDesktopSite(_ app: XCUIApplication) {
        ToolbarScreen(app: app).tapSettingsMenuButton()
        let item = MainMenuSelectors().DESKTOP_SITE.element(in: app)
        if item.waitForExistence(timeout: 10) {
            item.tap()
        } else {
            MainMenuScreen(app: app).closeMenu()
            ToolbarScreen(app: app).toggleRequestDesktopSiteFromReloadMenu()
        }
    }

    private func page(_ label: String) throws -> URL {
        return try XCTUnwrap(URL(string: "\(server)/page/\(label)"))
    }

    private func openURL(scheme: String, page: URL) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open-url"
        components.queryItems = [URLQueryItem(name: "url", value: page.absoluteString)]
        return try XCTUnwrap(components.url)
    }

    /// Waits until the server has `count` visits to `label` that the page's script reported back.
    private func waitForVisits(_ label: String, count: Int, timeout: TimeInterval = 90) throws {
        let deadline = Date().addingTimeInterval(timeout)
        var visits = 0
        while Date() < deadline {
            visits = try reportedVisits(label)
            if visits >= count { return }
            pause(2, label)
        }
        XCTFail("\(label): \(visits) of \(count) visits reported within \(Int(timeout)) s")
    }

    /// The number of visits to `label` once no new one has come for `quiet` seconds: the app reloads its tabs when
    /// its content blockers are ready, which can happen after the first load.
    private func settledVisits(_ label: String, quiet: TimeInterval = 10, timeout: TimeInterval = 60) throws -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var visits = try reportedVisits(label)
        var lastChange = Date()
        while Date() < deadline && Date().timeIntervalSince(lastChange) < quiet {
            pause(2, label)
            let current = try reportedVisits(label)
            if current != visits {
                visits = current
                lastChange = Date()
            }
        }
        return visits
    }

    private func reportedVisits(_ label: String) throws -> Int {
        let results = try XCTUnwrap(URL(string: "\(server)/results"))
        guard let data = try? Data(contentsOf: results),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: String]]]
        else { return 0 }
        return json[label]?.filter { $0["js"] != nil }.count ?? 0
    }

    private func pause(_ seconds: TimeInterval, _ label: String) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Waiting for \(label)")], timeout: seconds)
    }
}
