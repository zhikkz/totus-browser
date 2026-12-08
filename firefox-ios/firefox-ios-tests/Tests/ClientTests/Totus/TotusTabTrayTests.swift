// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

final class TotusTabTrayTests: XCTestCase {
    func testAvailablePanel_mapsSyncedTabsToTabs() {
        XCTAssertEqual(TabTrayPanelType.syncedTabs.availablePanel, .tabs)
        XCTAssertEqual(TabTrayPanelType.tabs.availablePanel, .tabs)
        XCTAssertEqual(TabTrayPanelType.privateTabs.availablePanel, .privateTabs)
    }

    @MainActor
    func testState_neverSelectsSyncedTabs() {
        let subject = TabTrayState(windowUUID: .XCTestDefaultUUID, panelType: .syncedTabs)

        XCTAssertEqual(subject.selectedPanel, .tabs)
        XCTAssertFalse(subject.isSyncTabsPanel)
    }

    @MainActor
    func testState_keepsPrivateTabs() {
        let subject = TabTrayState(windowUUID: .XCTestDefaultUUID, panelType: .privateTabs)

        XCTAssertEqual(subject.selectedPanel, .privateTabs)
    }
}
