// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import XCTest

@testable import Client

final class TotusTestFingerprintLaunchTests: XCTestCase {
    func testApply_turnsTheFeatureOnAndAddsTheProfile() throws {
        let store = TotusMemoryProfileStore()
        let prefs = MockProfilePrefs()

        let applied = try TotusTestFingerprintLaunch.apply(
            arguments: ["-Other", LaunchArguments.TotusTestFingerprintPrefix + "Asia/Kathmandu"],
            store: store,
            prefs: prefs
        )

        XCTAssertTrue(applied)
        XCTAssertEqual(prefs.boolForKey(TotusFeatureFlags.key(for: .fingerprint)), true)
        let profile = try XCTUnwrap(store.list.profile(withID: TotusTestFingerprintLaunch.profileID))
        XCTAssertTrue(profile.usesFingerprint)
        XCTAssertEqual(profile.fingerprint?.timeZone, "Asia/Kathmandu")
        XCTAssertEqual(profile.fingerprint?.seed, TotusTestFingerprintLaunch.seed)
    }

    func testApply_withoutTheArgument_changesNothing() throws {
        let store = TotusMemoryProfileStore()
        let prefs = MockProfilePrefs()

        XCTAssertFalse(try TotusTestFingerprintLaunch.apply(arguments: ["-Other"], store: store, prefs: prefs))

        XCTAssertNil(prefs.boolForKey(TotusFeatureFlags.key(for: .fingerprint)))
        XCTAssertNil(store.list.profile(withID: TotusTestFingerprintLaunch.profileID))
    }

    func testApply_refusesAnUnknownTimeZone() {
        let store = TotusMemoryProfileStore()

        XCTAssertThrowsError(try TotusTestFingerprintLaunch.apply(
            arguments: [LaunchArguments.TotusTestFingerprintPrefix + "Mars/Olympus"],
            store: store,
            prefs: MockProfilePrefs()
        )) {
            XCTAssertEqual($0 as? TotusTestFingerprintLaunchError, .unknownTimeZone)
        }
    }
}
