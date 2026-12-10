// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Opens the page of CI's User-Agent echo server in Safari twice (a freshly erased iPad's Safari can send another
/// string on its first load), asks Safari for the other site form (desktop on iPhone, mobile on iPad), then does the
/// same in Totus once the page has stopped reloading. The server records every visit; `ua_compare.py` checks that
/// each form of Totus matches Safari's on the same simulator.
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
        let safariDefaultLoads = try settledVisits(safariLabel)
        requestOtherSiteInSafari(device: device)
        try waitForVisits(safariLabel, count: safariDefaultLoads + 1)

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

    /// Asks Safari for the desktop site on iPhone, or the mobile site on iPad, from its page menu. Where that menu sits
    /// differs between Safari versions, so this tries each known way in, and on failure lists what Safari shows.
    private func requestOtherSiteInSafari(device: String) {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.activate()
        let item = device == "ipad" ? "Request Mobile Website" : "Request Desktop Website"
        let toggle = "ToggleDesktopMobileWebsite"
        let openers = ["PageFormatMenuButton", "Page Menu", "Page Settings", "Format Options", "MoreMenuButton", "More"]
        var seen: [String] = []
        for opener in openers {
            let button = element(named: opener, in: safari.buttons)
            guard button.waitForExistence(timeout: 3), button.isHittable else { continue }
            button.tap()
            if tap(item, in: safari) { return }
            let toggleButton = element(named: toggle, in: safari.buttons)
            if toggleButton.exists, toggleButton.label == item, tap(toggle, in: safari) { return }
            for submenu in ["More", "Show More", "Website Settings"] where tap(submenu, in: safari) {
                if tap(item, in: safari) { return }
            }
            seen.append("\(opener) → \(labels(in: safari))")
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        }
        XCTFail("Safari shows no \"\(item)\". Opened: \(seen.joined(separator: " ; ")). Buttons: \(labels(in: safari))")
    }

    private func element(named name: String, in query: XCUIElementQuery) -> XCUIElement {
        return query.matching(NSPredicate(format: "identifier == %@ OR label == %@", name, name)).firstMatch
    }

    /// Taps the button, or else any element, named `name`. Safari's page menu is longer than an iPhone's screen, so a
    /// button below its fold is scrolled to first.
    private func tap(_ name: String, in app: XCUIApplication) -> Bool {
        let button = element(named: name, in: app.buttons)
        let item = button.waitForExistence(timeout: 3) ? button : element(named: name, in: app.descendants(matching: .any))
        guard item.waitForExistence(timeout: 1) else { return false }
        for _ in 0..<6 where !item.isHittable {
            guard let list = [app.collectionViews, app.tables, app.scrollViews]
                .map(\.firstMatch)
                .first(where: { $0.exists && $0.isHittable }) else { break }
            list.swipeUp(velocity: .slow)
        }
        guard item.isHittable else { return false }
        item.tap()
        return true
    }

    private func labels(in app: XCUIApplication) -> String {
        let elements = app.buttons.allElementsBoundByIndex + app.menuItems.allElementsBoundByIndex
        let names = elements.prefix(60).map { $0.identifier.isEmpty ? $0.label : "\($0.identifier)|\($0.label)" }
        return names.joined(separator: ", ")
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
