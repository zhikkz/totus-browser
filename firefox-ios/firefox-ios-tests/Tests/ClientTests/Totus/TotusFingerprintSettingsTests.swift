// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusFingerprintSettingsTests: XCTestCase {
    // MARK: - Profiles

    func testProfile_withoutTheVersion2Fields_readsRealValues() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"Work"}"#
        let profile = try JSONDecoder.totusProfiles.decode(TotusProfile.self, from: Data(json.utf8))
        XCTAssertNil(profile.fingerprint)
        XCTAssertFalse(profile.usesFingerprint)
        XCTAssertEqual(profile.webRTC, .allowed)
        XCTAssertFalse(profile.blocksWebRTC)
    }

    func testDefaultProfile_neverUsesAFingerprint() {
        var profile = TotusProfile.makeDefault()
        profile.fingerprint = TotusFingerprintSettings()
        XCTAssertFalse(profile.usesFingerprint)

        var work = TotusProfile(name: "Work", color: .blue)
        work.fingerprint = profile.fingerprint
        XCTAssertTrue(work.usesFingerprint)
    }

    func testProfile_keepsItsFingerprintAndWebRTCModeWhenSaved() throws {
        let profile = TotusProfile(name: "Work",
                                   color: .red,
                                   fingerprint: makeSettings(),
                                   webRTC: .off,
                                   createdAt: Date(timeIntervalSince1970: 1_765_000_000))
        let decoded = try JSONDecoder.totusProfiles.decode(TotusProfile.self,
                                                           from: JSONEncoder.totusProfiles.encode(profile))
        XCTAssertEqual(decoded, profile)
        XCTAssertTrue(decoded.usesFingerprint)
    }

    func testFingerprint_withUnknownOrMissingFields_isOff() throws {
        let settings = try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(settings.isEnabled)
        XCTAssertNil(settings.timeZone)
        XCTAssertEqual(settings.geolocation, TotusGeolocationSetting())
    }

    func testFingerprint_ofEarlierBuilds_keepsItsTimeZoneAndLocationAndDropsWhatItNoLongerSets() throws {
        let json = #"{"isEnabled":true,"templateID":"iphone-16","seed":5,"addsNoise":true,"languages":["fr-FR"],"#
            + #""webGLVendor":"Vendor","webGLRenderer":"Renderer","timeZone":"Europe/Paris","#
            + #""geolocation":{"mode":"fixed","latitude":48.85,"longitude":2.35,"accuracy":20}}"#
        let settings = try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: Data(json.utf8))

        let location = TotusGeolocationSetting(mode: .fixed, latitude: 48.85, longitude: 2.35, accuracy: 20)
        XCTAssertEqual(settings, TotusFingerprintSettings(timeZone: "Europe/Paris", geolocation: location))
        let data = try JSONEncoder.totusProfiles.encode(settings)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(saved.keys), ["isEnabled", "timeZone", "geolocation"])
    }

    func testNeedsScript_onlyForALocationOtherThanTheOneAskedFor() throws {
        let json = #"{"isEnabled":true,"seed":5,"addsNoise":true,"timeZone":"Europe/Paris"}"#
        var settings = try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: Data(json.utf8))

        XCTAssertFalse(settings.needsScript, "Nothing is left of the noise of earlier builds")
        settings.geolocation.mode = .deny
        XCTAssertTrue(settings.needsScript)
        settings.geolocation.mode = .fixed
        XCTAssertTrue(settings.needsScript)
    }

    func testValidTimeZone_isOnlyOneTheSystemKnows() {
        var settings = TotusFingerprintSettings(timeZone: "Europe/Paris")
        XCTAssertEqual(settings.validTimeZone, "Europe/Paris")
        settings.timeZone = "Mars/Olympus"
        XCTAssertNil(settings.validTimeZone)
        settings.timeZone = nil
        XCTAssertNil(settings.validTimeZone)
    }

    func testWebRTC_followsTheSavedMode() {
        XCTAssertFalse(TotusProfile(name: "A", color: .red).blocksWebRTC)
        XCTAssertTrue(TotusProfile(name: "A", color: .red, webRTC: .off).blocksWebRTC)
        XCTAssertTrue(TotusProfile.makeDefault().webRTC == .allowed)
    }

    func testWebRTCMode_readsTheModesOfEarlierVersion2Lists() throws {
        let decoder = JSONDecoder.totusProfiles
        for (stored, mode) in [("offWhenProxied", TotusWebRTCMode.allowed), ("allowed", .allowed),
                               ("alwaysOff", .off), ("off", .off), ("future", .allowed)] {
            XCTAssertEqual(try decoder.decode(TotusWebRTCMode.self, from: Data("\"\(stored)\"".utf8)), mode, stored)
        }
        XCTAssertEqual(try JSONEncoder.totusProfiles.encode(TotusWebRTCMode.off), Data("\"off\"".utf8))
    }

    func testDuplicate_copiesTheFingerprintAndWebRTCMode() {
        let original = TotusProfile(name: "Work", color: .red, fingerprint: makeSettings(), webRTC: .off)
        let copy = original.duplicate(named: "Work 2")
        XCTAssertEqual(copy.webRTC, .off)
        XCTAssertEqual(copy.fingerprint, original.fingerprint)
        XCTAssertNil(TotusProfile(name: "Plain", color: .blue).duplicate(named: "Plain 2").fingerprint)
    }

    func testGeolocation_fixedNeedsCoordinatesOnEarth() {
        XCTAssertTrue(TotusGeolocationSetting(mode: .fixed, latitude: 31.2, longitude: 121.5).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 91, longitude: 0).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 0, longitude: 181).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 0, longitude: 0, accuracy: 0).isValid)
        XCTAssertTrue(TotusGeolocationSetting(mode: .deny, latitude: 91).isValid)
    }

    // MARK: - Profile list migration

    func testAppMigrator_bringsAVersion1ListTo3KeepingItsProfiles() throws {
        let work = UUID()
        let version1 = Data("""
        {"version":1,"profiles":[{"id":"\(TotusProfile.defaultID.uuidString)","name":""},
         {"id":"\(work.uuidString)","name":"Work","color":"red","note":"n","createdAt":"2026-12-01T08:00:00Z",
          "proxy":{"kind":"https","host":"proxy.example","port":443,"hasCredential":true}}]}
        """.utf8)
        let migrator = TotusProfileListMigrator.app
        XCTAssertEqual(migrator.currentVersion, 3)

        let migrated = try migrator.migrate(version1, from: try migrator.version(of: version1))
        let list = try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: migrated)

        XCTAssertEqual(list.version, 3)
        let profile = try XCTUnwrap(list.profile(withID: work))
        XCTAssertEqual(profile.name, "Work")
        XCTAssertEqual(profile.color, .red)
        XCTAssertEqual(profile.createdAt, Date(timeIntervalSince1970: 1_796_112_000))
        XCTAssertNil(profile.fingerprint)
        XCTAssertTrue(profile.blocksWebRTC)
    }

    func testFileStore_keepsTheVersion1ListBesideTheMigratedOne() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusFingerprintSettingsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TotusProfileFileStore(directory: directory, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Data(#"{"version":1,"profiles":[{"id":"\#(TotusProfile.defaultID.uuidString)"}]}"#.utf8)
        try original.write(to: store.fileURL)

        let list = try store.load()

        XCTAssertEqual(list.version, 3)
        let backup = directory.appendingPathComponent("profiles-v1-1800000000.json")
        XCTAssertTrue(try Data(contentsOf: backup) == original)
    }

    // MARK: - Export, import and editor

    @MainActor
    func testExportFile_keepsTheFingerprintAndReadsOldFilesWithoutIt() throws {
        let entry = TotusProfileExportFile.Entry(name: "Work",
                                                 color: .red,
                                                 note: "",
                                                 fingerprint: makeSettings(),
                                                 webRTC: .off,
                                                 cookies: nil)
        let file = TotusProfileExportFile(exportedAt: Date(timeIntervalSince1970: 1_800_000_000), profiles: [entry])
        XCTAssertEqual(file.version, 3)
        let read = try TotusProfileTransfer.read(try JSONEncoder.totusProfiles.encode(file))
        XCTAssertEqual(read.profiles, [entry])

        let version1 = #"{"format":"totus.profiles","version":1,"exportedAt":"2027-01-15T08:00:00Z","#
            + #""profiles":[{"name":"Old"}]}"#
        let old = try TotusProfileTransfer.read(Data(version1.utf8))
        XCTAssertNil(old.profiles.first?.fingerprint)
        XCTAssertEqual(old.profiles.first?.webRTC, .allowed)
    }

    func testDraft_givesANewProfileItsFingerprintAndKeepsAnExistingOnes() {
        let settings = makeSettings()
        var draft = TotusProfileDraft(profile: nil, newFingerprint: settings)
        draft.name = "New"
        draft.webRTC = .allowed
        XCTAssertEqual(draft.profile().fingerprint, settings)
        XCTAssertEqual(draft.profile().webRTC, .allowed)

        let saved = TotusProfile(name: "Old", color: .blue, webRTC: .off)
        let edit = TotusProfileDraft(profile: saved, newFingerprint: settings)
        XCTAssertNil(edit.profile().fingerprint, "Editing does not turn fingerprinting on")
        XCTAssertEqual(edit.profile().webRTC, .off)
    }

    // MARK: - Helpers

    private func makeSettings() -> TotusFingerprintSettings {
        TotusFingerprintSettings(timeZone: "Europe/London",
                                 geolocation: TotusGeolocationSetting(mode: .fixed, latitude: 51.5, longitude: -0.12))
    }
}
