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

    func testFingerprint_turnedOnTheFirstTime_getsTheNewSettings() {
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green))
        let new = TotusFingerprintSettings(templateID: TotusDeviceTemplate.thisDeviceID, seed: 7)

        draft.setUsesFingerprint(false, new: new)
        XCTAssertNil(draft.fingerprint)
        draft.setUsesFingerprint(true, new: new)

        XCTAssertTrue(draft.usesFingerprint)
        XCTAssertEqual(draft.profile().fingerprint, new)
    }

    func testFingerprint_turnedOffAndOnAgain_keepsItsSeedAndTimeZone() {
        let settings = TotusFingerprintSettings(templateID: TotusDeviceTemplate.thisDeviceID,
                                                seed: 7,
                                                timeZone: "Asia/Tokyo")
        let other = TotusFingerprintSettings(templateID: TotusDeviceTemplate.thisDeviceID, seed: 8)
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings))

        draft.setUsesFingerprint(false, new: other)
        XCTAssertFalse(draft.usesFingerprint)
        XCTAssertEqual(draft.fingerprint?.seed, 7)
        XCTAssertEqual(draft.fingerprint?.timeZone, "Asia/Tokyo")
        draft.setUsesFingerprint(true, new: other)

        XCTAssertEqual(draft.profile().fingerprint, settings)
    }

    func testNewNoise_changesOnlyTheSeed() {
        let settings = TotusFingerprintSettings(templateID: TotusDeviceTemplate.thisDeviceID,
                                                seed: 7,
                                                timeZone: "Asia/Tokyo")
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings))
        var generator = SeededGenerator(seed: 1)

        draft.renewNoise(using: &generator)

        XCTAssertNotEqual(draft.fingerprint?.seed, 7)
        var expected = settings
        expected.seed = draft.fingerprint?.seed ?? 7
        XCTAssertEqual(draft.fingerprint, expected)
    }

    func testFixedLocation_outOfRange_isAProblemOnlyWhileTheFingerprintIsOn() {
        let settings = TotusFingerprintSettings(
            templateID: TotusDeviceTemplate.thisDeviceID,
            seed: 7,
            geolocation: TotusGeolocationSetting(mode: .fixed, latitude: 91, longitude: 0)
        )
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings))

        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.fingerprint?.geolocation.latitude = 90
        XCTAssertTrue(draft.isValid)
        draft.fingerprint?.geolocation.longitude = -180.5
        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.setUsesFingerprint(false, new: settings)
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
