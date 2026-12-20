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
        let routes = TotusProfileRoutes()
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
    func testAuxiliaryWebView_keepsNothingAndChecksTheWindowsProfile() {
        let routes = makeRoutes()
        routes.setAvailable(false, forProfile: work)
        routes.setAvailable(true, forProfile: home)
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
    func testAuxiliaryWebView_anUnavailableProfile_cannotConnect() {
        let routes = makeRoutes()
        let configuration = WKWebViewConfiguration()

        TotusAuxiliaryWebView.prepare(configuration, forWindow: windowA, routes: routes)

        XCTAssertEqual(configuration.websiteDataStore.proxyConfigurations.count, 1)
    }

    // MARK: - Helpers

    /// Window A shows `work`, window B shows `home` and was used last.
    private func makeRoutes() -> TotusProfileRoutes {
        let routes = TotusProfileRoutes()
        routes.setProfileID(work, inWindow: windowA)
        routes.setProfileID(home, inWindow: windowB)
        return routes
    }
}
