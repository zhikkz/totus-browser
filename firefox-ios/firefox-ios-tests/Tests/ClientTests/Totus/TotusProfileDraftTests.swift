// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusProfileDraftTests: XCTestCase {
    private static let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewDraft_needsANameAndConnectsDirectly() {
        var draft = TotusProfileDraft(profile: nil, newColor: .green)

        XCTAssertTrue(draft.isNew)
        XCTAssertFalse(draft.isDefault)
        XCTAssertEqual(draft.color, .green)
        XCTAssertEqual(draft.problems, [.missingName])
        draft.name = "   "
        XCTAssertEqual(draft.problems, [.missingName])

        draft.name = "  Work "
        draft.note = " Shared laptop\n"
        XCTAssertTrue(draft.isValid)
        let profile = draft.profile(createdAt: Self.createdAt)
        let expected = TotusProfile(id: draft.id,
                                    name: "Work",
                                    color: .green,
                                    note: "Shared laptop",
                                    createdAt: Self.createdAt)
        XCTAssertEqual(profile, expected)
    }

    func testFingerprint_turnedOnTheFirstTime_startsWithTheDevicesOwnValues() {
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green))

        draft.setUsesFingerprint(false)
        XCTAssertNil(draft.fingerprint)
        draft.setUsesFingerprint(true)

        XCTAssertTrue(draft.usesFingerprint)
        XCTAssertEqual(draft.profile().fingerprint, TotusFingerprintSettings())
    }

    func testFingerprint_turnedOffAndOnAgain_keepsItsTimeZoneAndLocation() {
        let settings = TotusFingerprintSettings(timeZone: "Asia/Tokyo", geolocation: .init(mode: .deny))
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings))

        draft.setUsesFingerprint(false)
        XCTAssertFalse(draft.usesFingerprint)
        XCTAssertEqual(draft.fingerprint?.timeZone, "Asia/Tokyo")
        XCTAssertEqual(draft.fingerprint?.geolocation.mode, .deny)
        draft.setUsesFingerprint(true)

        XCTAssertEqual(draft.profile().fingerprint, settings)
    }

    func testFixedLocation_outOfRange_isAProblemOnlyWhileTheFingerprintIsOn() {
        let location = TotusGeolocationSetting(mode: .fixed, latitude: 91, longitude: 0)
        let settings = TotusFingerprintSettings(geolocation: location)
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings))

        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.fingerprint?.geolocation.latitude = 90
        XCTAssertTrue(draft.isValid)
        draft.fingerprint?.geolocation.longitude = -180.5
        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.setUsesFingerprint(false)
        XCTAssertTrue(draft.isValid)
    }

    func testBookmarks_areSeparateUnlessTheProfileShares() {
        var draft = TotusProfileDraft(profile: nil, newColor: .green)
        draft.name = "Work"
        XCTAssertFalse(draft.sharesBookmarks)
        XCTAssertFalse(draft.profile(createdAt: Self.createdAt).sharesBookmarks)

        let sharing = TotusProfile(name: "Work", color: .blue, sharesBookmarks: true)
        var editing = TotusProfileDraft(profile: sharing, newColor: .green)
        XCTAssertTrue(editing.sharesBookmarks)
        editing.sharesBookmarks = false
        XCTAssertFalse(editing.profile(createdAt: Self.createdAt).sharesBookmarks)

        var home = TotusProfileDraft(profile: .makeDefault(), newColor: .green)
        home.sharesBookmarks = true
        XCTAssertFalse(home.profile(createdAt: Self.createdAt).sharesBookmarks, "The default profile has its own")
    }

    func testDefaultProfile_canKeepItsEmptyName() {
        let draft = TotusProfileDraft(profile: .makeDefault())

        XCTAssertTrue(draft.isDefault)
        XCTAssertFalse(draft.isNew)
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.profile(), .makeDefault())
    }

    func testEditing_keepsTheProfilesIDAndCreationDate() {
        let work = TotusProfile(name: "Work",
                                color: .red,
                                note: "n",
                                createdAt: Self.createdAt)
        var draft = TotusProfileDraft(profile: work)

        XCTAssertEqual(draft.id, work.id)
        XCTAssertEqual(draft.profile(createdAt: Date()), work)

        draft.name = "Office"
        XCTAssertEqual(draft.profile().createdAt, Self.createdAt)
        XCTAssertEqual(draft.profile().name, "Office")
        XCTAssertTrue(draft.warnsOfFraudulentWebsites)
        draft.warnsOfFraudulentWebsites = false
        XCTAssertFalse(draft.profile().warnsOfFraudulentWebsites)
    }
}
