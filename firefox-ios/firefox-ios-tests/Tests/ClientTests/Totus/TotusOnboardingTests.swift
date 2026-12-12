// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Localizations
import MozillaAppServices
import XCTest

@testable import Client

final class TotusOnboardingTests: XCTestCase {
    func testMessagingHelper_onlyLiteralTruePasses() throws {
        let subject = TotusMessagingHelper()

        XCTAssertTrue(try subject.evalJexl(expression: "true"))
        XCTAssertTrue(try subject.evalJexl(expression: " true\n"))
        XCTAssertFalse(try subject.evalJexl(expression: "false"))
        XCTAssertFalse(try subject.evalJexl(expression: "is_default_browser == false"))
        XCTAssertFalse(try subject.evalJexl(expression: "'app_cycle.foreground'|eventSum('Years', 1, 0) > 3"))
    }

    func testMessagingHelper_returnsTemplatesUnchanged() {
        let subject = TotusMessagingHelper()

        XCTAssertNil(subject.getUuid(template: "{uuid}"))
        XCTAssertEqual(subject.stringFormat(template: "Hello", uuid: nil), "Hello")
    }

    func testExperiments_usesTotusMessagingHelper() {
        XCTAssertTrue(Experiments.createJexlHelper() is TotusMessagingHelper)
    }

    func testOnboarding_keepsAlwaysCardsAndDropsSyncSignIn() {
        setupCards([
            CardSpec(name: "Welcome", action: .forwardOneCard, order: 1),
            CardSpec(name: "Sync", action: .syncSignIn, order: 2),
            CardSpec(name: "Theme", action: .forwardOneCard, order: 3),
        ])
        let subject = NimbusOnboardingKitFeatureLayer(
            onboardingVariant: .modern,
            with: NimbusMessagingHelperUtility(createMessageHelper: { TotusMessagingHelper() })
        )

        let model = subject.getOnboardingModel(for: .freshInstall)

        XCTAssertEqual(model.cards.map(\.name), ["Welcome", "Theme"])
    }

    func testOnboarding_dropsDefaultBrowserCards() {
        setupCards([
            CardSpec(name: "Welcome", action: .openInstructionsPopup, order: 1),
            CardSpec(name: "Default", action: .setDefaultBrowser, order: 2),
            CardSpec(name: "Toolbar", action: .forwardOneCard, order: 3),
            CardSpec(name: "Theme", action: .forwardOneCard, order: 4),
        ])
        let subject = NimbusOnboardingKitFeatureLayer(
            onboardingVariant: .modern,
            with: NimbusMessagingHelperUtility(createMessageHelper: { TotusMessagingHelper() }),
            isIpad: false
        )

        let model = subject.getOnboardingModel(for: .freshInstall)

        XCTAssertEqual(model.cards.map(\.name), ["Toolbar", "Theme"])
    }

    func testDisabledNimbus_looksUpFeatureTextInTheStringBundles() {
        _ = Experiments.shared
        let bundles = NilVariables.instance.resourceBundles

        XCTAssertTrue(bundles.contains(Strings.bundle))
        XCTAssertEqual(bundles.getString(named: "Onboarding/Onboarding.Modern.BrandRefresh.Customization.Theme.Title.v148"),
                       "Pick your theme")
    }

    func testChineseStrings_holdTheFeatureText() {
        let bundles = [Bundle.main, Strings.bundle].compactMap { $0.fallbackTranslationBundle(language: "zh-CN") }

        XCTAssertFalse(bundles.isEmpty, "No zh-CN strings in the app or its string bundle")
        XCTAssertEqual(bundles.getString(named: "Onboarding/Onboarding.Modern.BrandRefresh.Customization.Theme.Title.v148"),
                       "选取主题")
    }

    // MARK: - Helpers

    private struct CardSpec {
        let name: String
        let action: OnboardingActions
        let order: Int
    }

    private func setupCards(_ specs: [CardSpec]) {
        var cards: [String: NimbusOnboardingCardData] = [:]
        for spec in specs {
            cards[spec.name] = NimbusOnboardingCardData(
                body: "Body",
                buttons: NimbusOnboardingButtons(primary: NimbusOnboardingButton(action: spec.action, title: "Button")),
                cardType: .basic,
                disqualifiers: ["NEVER"],
                image: .welcomeGlobe,
                instructionsPopup: nil,
                link: nil,
                multipleChoiceButtons: [],
                onboardingType: .freshInstall,
                order: spec.order,
                prerequisites: ["ALWAYS"],
                title: spec.name,
                uiVariant: .modern
            )
        }
        FxNimbus.shared.features.onboardingFrameworkFeature.with { _ in
            OnboardingFrameworkFeature(cards: cards, conditions: ["ALWAYS": "true", "NEVER": "false"], dismissable: true)
        }
    }
}
