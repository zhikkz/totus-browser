// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import WebKit
import XCTest
@testable import Client

final class TotusWindowProfileTests: XCTestCase {
    private let work = UUID()
    private let home = UUID()
    private let windowA = WindowUUID()
    private let windowB = WindowUUID()

    // MARK: - Routes

    func testRoutes_eachWindowKeepsItsProfile() {
        let routes = TotusProxyRoutes()
        routes.setProfileID(work, inWindow: windowA)
        routes.setProfileID(nil, inWindow: windowB)

        XCTAssertEqual(routes.profileID(inWindow: windowA), work)
        XCTAssertNil(routes.profileID(inWindow: windowB))
    }

    func testRoutes_withoutAWindow_useTheWindowInUse() {
        let routes = makeRoutes()

        XCTAssertEqual(routes.profileID(inWindow: nil), home)
        routes.activateWindow(windowA)
        XCTAssertEqual(routes.profileID(inWindow: nil), work)
        XCTAssertEqual(routes.profileID(inWindow: WindowUUID()), work)
    }

    func testRoutes_aClosedWindow_usesTheActiveProfile() {
        let routes = makeRoutes()

        routes.removeWindow(windowA)

        XCTAssertEqual(routes.profileID(inWindow: windowA), home)
    }

    func testWindowContext_givesTheProfileOfTheBoundWindow() {
        let routes = makeRoutes()

        let inA = TotusWindowContext.$window.withValue(windowA) { routes.profileID(inWindow: nil) }

        XCTAssertEqual(inA, work)
        XCTAssertEqual(routes.profileID(inWindow: nil), home)
    }

    func testWindowContext_isKeptByTasksStartedWithIt() async {
        let routes = makeRoutes()

        let inTask = await TotusWindowContext.$window.withValue(windowA) {
            await Task { routes.profileID(inWindow: nil) }.value
        }

        XCTAssertEqual(inTask, work)
    }

    func testSessionSlot_forAWindow_usesItsProfile() {
        let routes = makeRoutes()
        let slot = TotusSessionSlot(routes: routes, makeConfiguration: { .ephemeral })

        XCTAssertEqual(slot.session(forWindow: windowA).route.profileID, work)
        XCTAssertEqual(slot.session(forWindow: windowB).route.profileID, home)
        XCTAssertEqual(slot.session().route.profileID, home)
    }

    // MARK: - Web views outside the tabs

    @MainActor
    func testAuxiliaryWebView_keepsNothingAndUsesTheWindowsProxy() {
        let routes = makeRoutes()
        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: work)
        routes.setConfigurations([], forProfile: home)
        let inA = WKWebViewConfiguration()
        let inB = WKWebViewConfiguration()

        TotusAuxiliaryWebView.prepare(inA, forWindow: windowA, routes: routes)
        TotusAuxiliaryWebView.prepare(inB, forWindow: windowB, routes: routes)

        XCTAssertFalse(inA.websiteDataStore.isPersistent)
        XCTAssertEqual(inA.websiteDataStore.proxyConfigurations.count, 1)
        XCTAssertTrue(inB.websiteDataStore.proxyConfigurations.isEmpty)
        XCTAssertFalse(inA.websiteDataStore === inB.websiteDataStore)
    }

    @MainActor
    func testAuxiliaryWebView_aProfileWithoutItsProxySetUp_cannotConnect() {
        let routes = makeRoutes()
        let configuration = WKWebViewConfiguration()

        TotusAuxiliaryWebView.prepare(configuration, forWindow: windowA, routes: routes)

        XCTAssertEqual(configuration.websiteDataStore.proxyConfigurations.count, 1)
    }

    @MainActor
    func testSafari_opensOnlyFromAProfileThatConnectsDirectly() {
        let routes = TotusProxyRoutes()
        let defaultStore = WKWebsiteDataStore.nonPersistent()
        let stores = TotusWebsiteDataStores(makePersistentStore: { _ in .nonPersistent() },
                                            makeDefaultStore: { defaultStore },
                                            removePersistentStore: { _ in })
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = defaultStore
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let unknownConfiguration = WKWebViewConfiguration()
        unknownConfiguration.websiteDataStore = .nonPersistent()
        let unknownWebView = WKWebView(frame: .zero, configuration: unknownConfiguration)

        routes.setConfigurations([], forProfile: nil)
        XCTAssertTrue(TotusAuxiliaryWebView.mayOpenInSafari(from: webView, stores: stores, routes: routes))
        XCTAssertFalse(TotusAuxiliaryWebView.mayOpenInSafari(from: unknownWebView, stores: stores, routes: routes))

        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: nil)
        XCTAssertFalse(TotusAuxiliaryWebView.mayOpenInSafari(from: webView, stores: stores, routes: routes))
    }

    @MainActor
    func testSafariBypassAlert_tellsHowToInstallAConfigurationProfile() {
        let calendar = TotusAuxiliaryWebView.safariBypassesProxyAlert(for: .calendar)
        let configurationProfile = TotusAuxiliaryWebView.safariBypassesProxyAlert(for: .configurationProfile)

        XCTAssertEqual(calendar.message, TotusStrings.Profiles.safariBypassMessage)
        XCTAssertEqual(configurationProfile.message, TotusStrings.Profiles.safariBypassConfigurationProfileMessage)
        XCTAssertEqual(configurationProfile.title, TotusStrings.Profiles.safariBypassTitle)
        XCTAssertEqual(configurationProfile.actions.map(\.title), [TotusStrings.Profiles.ok])
    }

    // MARK: - Helpers

    /// Window A shows `work`, window B shows `home` and was used last.
    private func makeRoutes() -> TotusProxyRoutes {
        let routes = TotusProxyRoutes()
        routes.setProfileID(work, inWindow: windowA)
        routes.setProfileID(home, inWindow: windowB)
        return routes
    }
}
