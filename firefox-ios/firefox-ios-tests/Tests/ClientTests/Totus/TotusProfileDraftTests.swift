// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusProfileDraftTests: XCTestCase {
    private static let credential = TotusProxyCredential(username: "user", password: "secret")
    private static let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewDraft_needsANameAndConnectsDirectly() {
        var draft = TotusProfileDraft(profile: nil, credential: nil, newColor: .green)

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
                                    proxy: nil,
                                    createdAt: Self.createdAt)
        XCTAssertEqual(profile, expected)
        XCTAssertEqual(draft.credentialChange, .keep)
    }

    func testFingerprint_turnedOnTheFirstTime_getsTheNewSettings() {
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green), credential: nil)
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
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings),
                                      credential: nil)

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
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings),
                                      credential: nil)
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
        var draft = TotusProfileDraft(profile: TotusProfile(name: "Work", color: .green, fingerprint: settings),
                                      credential: nil)

        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.fingerprint?.geolocation.latitude = 90
        XCTAssertTrue(draft.isValid)
        draft.fingerprint?.geolocation.longitude = -180.5
        XCTAssertEqual(draft.problems, [.invalidLocation])
        draft.setUsesFingerprint(false, new: settings)
        XCTAssertTrue(draft.isValid)
    }

    func testBookmarks_areSeparateUnlessTheProfileShares() {
        var draft = TotusProfileDraft(profile: nil, credential: nil, newColor: .green)
        draft.name = "Work"
        XCTAssertFalse(draft.sharesBookmarks)
        XCTAssertFalse(draft.profile(createdAt: Self.createdAt).sharesBookmarks)

        let sharing = TotusProfile(name: "Work", color: .blue, sharesBookmarks: true)
        var editing = TotusProfileDraft(profile: sharing, credential: nil, newColor: .green)
        XCTAssertTrue(editing.sharesBookmarks)
        editing.sharesBookmarks = false
        XCTAssertFalse(editing.profile(createdAt: Self.createdAt).sharesBookmarks)

        var home = TotusProfileDraft(profile: .makeDefault(), credential: nil, newColor: .green)
        home.sharesBookmarks = true
        XCTAssertFalse(home.profile(createdAt: Self.createdAt).sharesBookmarks, "The default profile has its own")
    }

    func testDefaultProfile_canKeepItsEmptyName() {
        let draft = TotusProfileDraft(profile: .makeDefault(), credential: nil)

        XCTAssertTrue(draft.isDefault)
        XCTAssertFalse(draft.isNew)
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.profile(), .makeDefault())
    }

    func testEditing_keepsTheProfilesIDAndCreationDate() {
        let work = TotusProfile(name: "Work",
                                color: .red,
                                note: "n",
                                proxy: TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080),
                                createdAt: Self.createdAt)
        var draft = TotusProfileDraft(profile: work, credential: nil)

        XCTAssertEqual(draft.id, work.id)
        XCTAssertTrue(draft.usesProxy)
        XCTAssertEqual(draft.proxyKind, .socks5)
        XCTAssertEqual(draft.host, "proxy.example")
        XCTAssertEqual(draft.port, "1080")
        XCTAssertEqual(draft.profile(createdAt: Date()), work)

        draft.name = "Office"
        XCTAssertEqual(draft.profile().createdAt, Self.createdAt)
        XCTAssertEqual(draft.profile().name, "Office")
        XCTAssertTrue(draft.warnsOfFraudulentWebsites)
        draft.warnsOfFraudulentWebsites = false
        XCTAssertFalse(draft.profile().warnsOfFraudulentWebsites)
    }

    func testProxy_needsAServerAndAPortFrom1To65535() {
        var draft = makeProxyDraft()
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.profile().proxy, TotusProxySettings(kind: .http, host: "proxy.example", port: 8080))

        for (host, port) in [("", "8080"), ("proxy.example", ""), ("proxy.example", "0"), ("proxy.example", "65536"),
                             ("proxy.example", "80a"), ("proxy example", "8080"), ("proxy.example/path", "8080")] {
            draft.host = host
            draft.port = port
            XCTAssertEqual(draft.problems, [.invalidServer], "\(host):\(port)")
        }

        draft.host = " [::1] "
        draft.port = " 65535 "
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.profile().proxy?.host, "[::1]")
        XCTAssertEqual(draft.profile().proxy?.port, 65535)

        draft.host = ""
        draft.usesProxy = false
        XCTAssertTrue(draft.isValid, "A proxy that is off is not checked")
        XCTAssertNil(draft.profile().proxy)
    }

    func testCredential_aPasswordNeedsAUsername() {
        var draft = makeProxyDraft()
        draft.password = "secret"
        XCTAssertEqual(draft.problems, [.passwordWithoutUsername])

        draft.username = "user"
        XCTAssertTrue(draft.isValid)
        draft.password = ""
        XCTAssertTrue(draft.isValid, "Some proxies take a username alone")
        XCTAssertEqual(draft.credentialChange, .set(TotusProxyCredential(username: "user", password: "")))
    }

    func testCredential_canBeAtMost255Bytes() {
        var draft = makeProxyDraft()
        draft.username = String(repeating: "a", count: 255)
        draft.password = String(repeating: "密", count: 85)
        XCTAssertTrue(draft.isValid)

        draft.password += "a"
        XCTAssertEqual(draft.problems, [.credentialTooLong])
        draft.password = ""
        draft.username += "a"
        XCTAssertEqual(draft.problems, [.credentialTooLong])
    }

    func testCredentialChange_followsWhatTheEditorChanged() {
        var proxy = TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080)
        proxy.hasCredential = true
        let work = TotusProfile(name: "Work", color: .blue, proxy: proxy)
        var draft = TotusProfileDraft(profile: work, credential: Self.credential)
        XCTAssertEqual(draft.username, "user")
        XCTAssertEqual(draft.password, "secret")
        XCTAssertEqual(draft.credentialChange, .keep)
        XCTAssertEqual(draft.profile().proxy?.hasCredential, true)

        draft.password = "changed"
        XCTAssertEqual(draft.credentialChange, .set(TotusProxyCredential(username: "user", password: "changed")))

        draft.username = ""
        draft.password = ""
        XCTAssertEqual(draft.credentialChange, .remove)
        XCTAssertEqual(draft.profile().proxy?.hasCredential, false)

        draft = TotusProfileDraft(profile: work, credential: Self.credential)
        draft.usesProxy = false
        XCTAssertEqual(draft.credentialChange, .remove, "Turning the proxy off deletes its password")
    }

    func testCredentialChange_ofANewProxy_setsItsPassword() {
        var draft = makeProxyDraft()
        draft.username = "user"
        draft.password = "secret"

        XCTAssertEqual(draft.credentialChange, .set(Self.credential))
        XCTAssertEqual(draft.profile().proxy?.hasCredential, true)
    }

    private func makeProxyDraft() -> TotusProfileDraft {
        var draft = TotusProfileDraft(profile: nil, credential: nil)
        draft.name = "Work"
        draft.usesProxy = true
        draft.host = "proxy.example"
        draft.port = "8080"
        return draft
    }
}
