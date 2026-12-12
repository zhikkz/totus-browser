// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

/// Goes through the onboarding of a fresh install in English and in Simplified Chinese, and fails if a text on it is
/// a string's table and key instead of its text (the other Totus UI tests skip the onboarding). Runs only when CI
/// sets `TOTUS_URL_SCHEME`, like the traffic scenarios it runs before.
@MainActor
final class TotusOnboardingTextTests: XCTestCase {
    private static let maxScreens = 8

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = true
        guard ProcessInfo.processInfo.environment["TOTUS_URL_SCHEME"]?.isEmpty == false else {
            throw XCTSkip("TOTUS_URL_SCHEME is not set")
        }
    }

    override func tearDown() async throws {
        XCUIApplication().terminate()
        try await super.tearDown()
    }

    func testOnboardingTextInEnglish() {
        let texts = walkOnboarding(language: "en", locale: "en_US")
        XCTAssertTrue(texts.contains { $0.range(of: "[A-Za-z]{3}", options: .regularExpression) != nil },
                      "The English onboarding shows no English text: \(texts)")
    }

    func testOnboardingTextInChinese() {
        let texts = walkOnboarding(language: "zh-Hans", locale: "zh_CN")
        XCTAssertTrue(texts.contains { $0.range(of: "\\p{Han}", options: .regularExpression) != nil },
                      "The Chinese onboarding shows no Chinese text: \(texts)")
    }

    /// Launches a fresh install in `language`, taps each screen's primary button until the onboarding closes, and
    /// returns the texts it showed. Each one that looks like a string key fails the test. `ClearProfile` works only
    /// with `Test`, which starts the UI-test app delegate: without it the first walk marks the onboarding as seen
    /// and the second launch skips it.
    private func walkOnboarding(language: String, locale: String) -> [String] {
        let app = XCUIApplication()
        app.launchArguments = [
            LaunchArguments.Test,
            LaunchArguments.ClearProfile,
            LaunchArguments.DisableAnimations,
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale,
        ]
        app.launch()
        var shown: [String] = []
        for screen in 1...Self.maxScreens {
            let primary = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH 'PrimaryButton'")).firstMatch
            guard primary.waitForExistence(timeout: screen == 1 ? 30 : 10) else { break }
            let texts = (app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex)
                .map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            print("TotusOnboarding: \(language) screen \(screen): \(texts.joined(separator: " | "))")
            for text in texts where Self.looksLikeKey(text) {
                XCTFail("The \(language) onboarding shows a string key on screen \(screen): \(text)")
            }
            shown += texts
            primary.tap()
        }
        XCTAssertFalse(shown.isEmpty, "The \(language) onboarding did not show")
        app.terminate()
        return shown
    }

    /// Whether `text` is a string's `Table/Key` or a bare versioned key such as `Onboarding.Modern.Title.v148`.
    static func looksLikeKey(_ text: String) -> Bool {
        let tableAndKey = #"^[A-Za-z][A-Za-z ]*/[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+$"#
        let versionedKey = #"^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+\.v[0-9]+$"#
        return text.range(of: "\(tableAndKey)|\(versionedKey)", options: .regularExpression) != nil
    }
}
