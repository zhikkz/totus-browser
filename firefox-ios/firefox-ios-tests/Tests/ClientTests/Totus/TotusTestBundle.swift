// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
@testable import Client

/// The principal class of the ClientTests bundle, named in its Info.plist: XCTest makes it when it loads the bundle,
/// before any test runs. It starts the test timeline and sets up the app's tab event handlers with a profile without
/// a sync account.
///
/// The first tab manager made in a run sets up those handlers for the whole run with its own profile, and a mock
/// profile has a sync account. The sync handler then stored the tabs 5 s after each tab event of every later test,
/// asking the container for the window manager, and the test host crashed when the container had been reset by then.
@objc(TotusTestBundle)
final class TotusTestBundle: NSObject {
    private let timeline = TotusTestTimeline()

    override init() {
        super.init()
        if Thread.isMainThread {
            MainActor.assumeIsolated { TotusTestBundle.setUpTabEventHandlers() }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { TotusTestBundle.setUpTabEventHandlers() }
            }
        }
    }

    @MainActor
    private static func setUpTabEventHandlers() {
        let profile = MockProfile.unmanaged()
        profile.hasSyncableAccountMock = false
        GlobalTabEventHandlers.configure(with: profile)
    }
}
