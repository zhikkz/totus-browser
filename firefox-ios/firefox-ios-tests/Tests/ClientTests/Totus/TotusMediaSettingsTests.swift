// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import UIKit
import WebKit
import XCTest

@testable import Client

/// The switch in Settings > Video Downloads (D48), from its row to the scripts and the videos of an open tab.
@MainActor
final class TotusMediaSettingsTests: XCTestCase, StoreTestUtility {
    private var profile: MockProfile!
    private var tabManager: MockTabManager!
    var mockStore: MockStoreForMiddleware<AppState>!

    override func setUp() async throws {
        try await super.setUp()
        profile = makeProfile()
        tabManager = MockTabManager()
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile, injectedTabManager: tabManager)
        setupStore()
        TotusMediaScripts.shared.configure(prefs: profile.prefs)
    }

    override func tearDown() async throws {
        TotusMediaScripts.shared.configure(prefs: MockProfilePrefs())
        tabManager = nil
        profile = nil
        DependencyHelperMock().reset()
        resetStore()
        try await super.tearDown()
    }

    func testSwitch_isOnByDefault() throws {
        let control = UISwitch()
        control.isOn = false

        try makeSetting().displayBool(control)

        XCTAssertTrue(control.isOn)
    }

    func testSwitch_appliesToOpenTabs() async throws {
        let setting = try makeSetting()
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))
        let tab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)
        tab.createWebview(configuration: WKWebViewConfiguration())
        tabManager.tabs = [tab]
        let sniffer = TotusMediaSniffer(nativeToken: "native", isEnabled: { TotusMediaScripts.shared.isEnabled })
        tab.addContentScriptToCustomWorld(sniffer, name: TotusMediaSniffer.name())
        sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true)
        XCTAssertTrue(hasMediaScripts(tab))
        XCTAssertEqual(sniffer.page.candidates.map(\.url), [movie])

        turn(setting, on: false)

        XCTAssertFalse(TotusMediaScripts.shared.isEnabled)
        XCTAssertFalse(hasMediaScripts(tab))
        XCTAssertEqual(sniffer.page, TotusPageMedia())

        turn(setting, on: true)

        XCTAssertTrue(TotusMediaScripts.shared.isEnabled)
        XCTAssertTrue(hasMediaScripts(tab))
        await tab.close()
    }

    func setupAppState() -> AppState {
        return AppState()
    }

    // MARK: - Helpers

    private func makeSetting() throws -> BoolSetting {
        let subject = AppSettingsTableViewController(
            with: profile,
            and: tabManager,
            settingsDelegate: MockSettingsDelegate(),
            parentCoordinator: MockSettingsFlowDelegate(),
            gleanUsageReportingMetricsService: MockGleanUsageReportingMetricsService(profile: profile),
            appAuthenticator: MockAppAuthenticator(),
            applicationHelper: MockApplicationHelper()
        )
        let key = TotusFeatureFlags.key(for: .mediaSniffing)
        return try XCTUnwrap(subject.generateSettings()
            .flatMap { $0.children }
            .compactMap { $0 as? BoolSetting }
            .first { $0.prefKey == key })
    }

    private func turn(_ setting: BoolSetting, on: Bool) {
        let control = UISwitch()
        control.isOn = on
        setting.switchValueChanged(control)
    }

    private func hasMediaScripts(_ tab: Tab) -> Bool {
        let scripts = tab.webView?.configuration.userContentController.userScripts ?? []
        return scripts.contains { $0.source.contains(TotusMediaScripts.shared.nativeToken) }
    }
}
