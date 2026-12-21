// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Opens CreepJS in Safari, then from the privacy self-check of Totus's default profile and of a profile with a
/// fingerprint, and prints what each shows (`TotusSites:` lines) with screenshots, so the fingerprint's results can be
/// compared with Safari's. The self-check's table of what the page and a worker read is printed first. It checks
/// nothing about the site, which changes and can be down.
/// Runs only when CI sets `TOTUS_SITE_CHECKS`.
@MainActor
final class TotusFingerprintSitesTests: XCTestCase {
    private static let creepJS = "https://abrahamjuliot.github.io/creepjs/"
    private static let timeZone = "America/New_York"

    func testOpenCreepJSWithAndWithoutTheFingerprint() throws {
        guard ProcessInfo.processInfo.environment["TOTUS_SITE_CHECKS"] != nil else {
            throw XCTSkip("TOTUS_SITE_CHECKS is not set")
        }
        executionTimeAllowance = 25 * 60
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: Self.creepJS)))
        report("Safari", in: XCUIApplication(bundleIdentifier: "com.apple.mobilesafari"))
        let totus = XCUIApplication()
        totus.launchArguments = [
            LaunchArguments.Test,
            LaunchArguments.SkipIntro,
            LaunchArguments.SkipWhatsNew,
            LaunchArguments.SkipETPCoverSheet,
            LaunchArguments.SkipContextualHints,
            LaunchArguments.SkipTermsOfUse,
            LaunchArguments.SkipDefaultBrowserOnboarding,
            LaunchArguments.TotusTestFingerprintPrefix + Self.timeZone,
        ]
        totus.launch()
        for profile in ["Default", "Fingerprint"] {
            guard openSelfCheck(of: profile, in: totus) else { continue }
            report("Totus-\(profile)-self-check", in: totus, pages: 2, settle: 0)
            let link = totus.webViews.links["CreepJS"]
            for _ in 0..<6 where !(link.exists && link.isHittable) { totus.webViews.firstMatch.swipeUp() }
            guard link.exists else {
                XCTFail("The \(profile) profile's self-check has no CreepJS link")
                continue
            }
            link.tap()
            report("Totus-\(profile)", in: totus)
        }
    }

    /// Opens the profile's privacy self-check from the profiles page and waits for its values table.
    private func openSelfCheck(of profile: String, in app: XCUIApplication) -> Bool {
        let settings = app.tables[AccessibilityIdentifiers.Settings.tableViewController]
        let menu = app.buttons["TabToolbar.menuButton"]
        for _ in 0..<16 where !settings.exists && !(menu.exists && menu.isHittable) {
            app.webViews.firstMatch.swipeDown()
        }
        if !settings.exists { ToolbarScreen(app: app).openSettingsFromMenu() }
        guard settings.waitForExistence(timeout: 20) else {
            XCTFail("Settings did not open")
            return false
        }
        let profiles = app.cells["TotusProfiles.Setting"]
        for _ in 0..<12 where !(profiles.exists && profiles.isHittable) { settings.swipeUp() }
        guard profiles.exists else {
            XCTFail("Settings has no profiles row")
            return false
        }
        profiles.tap()
        let row = app.descendants(matching: .any).matching(identifier: "TotusProfiles.Row.\(profile)").firstMatch
        let item = app.buttons["Open Privacy Self-Check"]
        for _ in 0..<2 where !item.exists {
            guard row.waitForExistence(timeout: 20) else { break }
            row.press(forDuration: 1.5)
            _ = item.waitForExistence(timeout: 20)
        }
        guard item.exists else {
            XCTFail("The \(profile) profile's menu has no self-check item")
            return false
        }
        item.tap()
        let values = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Values:'")).firstMatch
        guard values.waitForExistence(timeout: 60) else {
            XCTFail("The \(profile) profile's self-check did not finish")
            return false
        }
        return true
    }

    /// Waits for the page's text, gives its scripts `settle` seconds, then prints every text it holds, in order, and
    /// keeps a screenshot of each of its first `pages` screens.
    private func report(_ name: String, in app: XCUIApplication, pages: Int = 12, settle: TimeInterval = 45) {
        let shown = app.webViews.staticTexts.firstMatch.waitForExistence(timeout: 60)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Settle \(name)")], timeout: max(settle, 1))
        let lines = shown ? texts(in: app.webViews.firstMatch) : ["no text after 60 s"]
        lines.enumerated().forEach { print("TotusSites: \($0.offset) \(name): \($0.element)") }
        let text = XCTAttachment(string: lines.joined(separator: "\n"))
        text.name = "\(name)-text"
        text.lifetime = .keepAlways
        add(text)
        for page in 0..<pages {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "\(name)-\(page)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.webViews.firstMatch.swipeUp()
        }
    }

    /// The labels of the static texts under `element`, in the order the page holds them, read from one snapshot.
    private func texts(in element: XCUIElement) -> [String] {
        guard let snapshot = try? element.snapshot() else { return ["no snapshot"] }
        var lines: [String] = []
        var pending: [XCUIElementSnapshot] = [snapshot]
        while let next = pending.popLast(), lines.count < 600 {
            let label = next.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if next.elementType == .staticText && !label.isEmpty && lines.last != label {
                lines.append(String(label.prefix(300)))
            }
            pending.append(contentsOf: next.children.reversed())
        }
        return lines
    }
}
