// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Opens the page of CI's User-Agent echo server in Safari and in Totus, then switches Totus to the other site mode
/// (desktop on iPhone, mobile on iPad). The server records every visit; `ua_compare.py` checks them afterwards.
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

        ToolbarScreen(app: app).toggleRequestDesktopSiteFromReloadMenu()
        try waitForVisits(totusLabel, count: 2)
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
        let results = try XCTUnwrap(URL(string: "\(server)/results"))
        let deadline = Date().addingTimeInterval(timeout)
        var visits = 0
        while Date() < deadline {
            if let data = try? Data(contentsOf: results),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: String]]] {
                visits = json[label]?.filter { $0["js"] != nil }.count ?? 0
                if visits >= count { return }
            }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Waiting for \(label)")], timeout: 2)
        }
        XCTFail("\(label): \(visits) of \(count) visits reported within \(Int(timeout)) s")
    }
}
