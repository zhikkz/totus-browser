// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest
@testable import Client

@MainActor
final class TotusTestBundleTests: XCTestCase {
    /// Without `TotusTestBundle`, the sync handler would ask the reset container for the window manager 5 s after the
    /// tab event, and the test host would crash.
    func testTabEvent_withASyncAccount_storesNoTabsAfterTheContainerIsReset() async throws {
        let profile = makeProfile()
        XCTAssertTrue(profile.hasSyncableAccount())
        DependencyHelperMock().bootstrapDependencies(injectedProfile: profile)
        GlobalTabEventHandlers.configure(with: profile)
        let tab = Tab(profile: profile, windowUUID: .XCTestDefaultUUID)

        TabEvent.post(.didGainFocus, for: tab)
        DependencyHelperMock().reset()
        try await Task.sleep(for: .seconds(6))

        XCTAssertEqual(profile.storeAndSyncTabsCalled, 0)
    }
}
