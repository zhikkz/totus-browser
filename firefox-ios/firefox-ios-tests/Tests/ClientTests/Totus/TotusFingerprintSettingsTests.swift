// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusFingerprintSettingsTests: XCTestCase {
    private static let iPhone15 = TotusDeviceDescription(family: .iPhone, screenWidth: 393, screenHeight: 852, scale: 3)

    // MARK: - Templates

    func testTemplates_haveUniqueIDsAndScreensOfTheirFamily() {
        let all = TotusDeviceTemplate.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertNil(TotusDeviceTemplate.template(withID: TotusDeviceTemplate.thisDeviceID))
        for template in all {
            XCTAssertLessThan(template.device.screenWidth, template.device.screenHeight, template.id)
            switch template.device.family {
            case .iPhone:
                XCTAssertTrue((320..<500).contains(template.device.screenWidth), template.id)
                XCTAssertTrue([2, 3].contains(template.device.scale), template.id)
            case .iPad:
                XCTAssertTrue((700..<1100).contains(template.device.screenWidth), template.id)
                XCTAssertEqual(template.device.scale, 2, template.id)
            }
        }
    }

    func testDeviceDescription_isInPortrait() {
        let landscape = TotusDeviceDescription(family: .iPad, screenWidth: 1180, screenHeight: 820, scale: 2)
        XCTAssertEqual(landscape, TotusDeviceDescription(family: .iPad, screenWidth: 820, screenHeight: 1180, scale: 2))
        XCTAssertEqual(TotusDeviceTemplate.matching(landscape).map(\.id),
                       ["ipad-10", "ipad-a16", "ipad-air-5", "ipad-air-11-m2", "ipad-air-11-m3"])
    }

    func testRandom_picksAModelWithTheDevicesFamilyAndScreen() throws {
        var generator = SeededGenerator(seed: 1)
        var picked = Set<String>()
        for _ in 0..<40 {
            let settings = TotusFingerprintSettings.random(for: Self.iPhone15, using: &generator)
            XCTAssertTrue(settings.isEnabled)
            XCTAssertNil(settings.timeZone)
            XCTAssertEqual(settings.geolocation.mode, .ask)
            XCTAssertFalse(settings.addsNoise, "Sites can notice the noise, so new profiles start without it")
            XCTAssertFalse(settings.needsScript)
            let template = try XCTUnwrap(TotusDeviceTemplate.template(withID: settings.templateID))
            XCTAssertEqual(template.device, Self.iPhone15)
            picked.insert(template.id)
        }
        XCTAssertTrue(picked.isSubset(of: ["iphone-14-pro", "iphone-15", "iphone-15-pro", "iphone-16"]))
        XCTAssertGreaterThan(picked.count, 1)
    }

    func testRandom_onADeviceNoModelMatches_keepsTheDevicesOwnValues() {
        let unknown = TotusDeviceDescription(family: .iPhone, screenWidth: 400, screenHeight: 900, scale: 3)
        var generator = SeededGenerator(seed: 2)
        let settings = TotusFingerprintSettings.random(for: unknown, using: &generator)
        XCTAssertEqual(settings.templateID, TotusDeviceTemplate.thisDeviceID)
    }

    func testRandom_givesEachProfileItsOwnSeed() {
        var generator = SeededGenerator(seed: 3)
        let seeds = (0..<20).map { _ in TotusFingerprintSettings.random(for: Self.iPhone15, using: &generator).seed }
        XCTAssertEqual(Set(seeds).count, seeds.count)
    }

    func testReseeded_keepsEverythingButTheSeed() {
        let settings = makeSettings()
        var generator = SeededGenerator(seed: 5)
        let copy = settings.reseeded(using: &generator)
        XCTAssertNotEqual(copy.seed, settings.seed)
        var expected = settings
        expected.seed = copy.seed
        XCTAssertEqual(copy, expected)
    }

    // MARK: - Profiles

    func testProfile_withoutTheVersion2Fields_readsRealValuesAndBlocksWebRTCWhenProxied() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"Work","#
            + #""proxy":{"kind":"socks5","host":"p","port":1080,"hasCredential":false}}"#
        let profile = try JSONDecoder.totusProfiles.decode(TotusProfile.self, from: Data(json.utf8))
        XCTAssertNil(profile.fingerprint)
        XCTAssertFalse(profile.usesFingerprint)
        XCTAssertEqual(profile.webRTC, .allowed)
        XCTAssertTrue(profile.blocksWebRTC)
    }

    func testDefaultProfile_neverUsesAFingerprint() {
        var profile = TotusProfile.makeDefault()
        profile.fingerprint = TotusFingerprintSettings(templateID: "iphone-16", seed: 3)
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
        XCTAssertEqual(settings.templateID, TotusDeviceTemplate.thisDeviceID)
        XCTAssertEqual(settings.geolocation, TotusGeolocationSetting())
    }

    func testFingerprint_ofEarlierBuilds_dropsTheLanguagesAndWebGLNamesItNoLongerSets() throws {
        let json = #"{"isEnabled":true,"templateID":"iphone-16","seed":5,"languages":["fr-FR"],"#
            + #""timeZone":"Europe/Paris","webGLVendor":"Vendor","webGLRenderer":"Renderer"}"#
        let settings = try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: Data(json.utf8))

        XCTAssertEqual(settings, TotusFingerprintSettings(templateID: "iphone-16", seed: 5, timeZone: "Europe/Paris"))
        let saved = try XCTUnwrap(String(data: JSONEncoder.totusProfiles.encode(settings), encoding: .utf8))
        XCTAssertFalse(saved.contains("languages") || saved.contains("webGL"), saved)
    }

    func testFingerprint_savedBeforeTheNoiseSwitch_keepsItsNoise() throws {
        let json = #"{"isEnabled":true,"templateID":"iphone-16","seed":5}"#
        let earlier = try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: Data(json.utf8))
        XCTAssertTrue(earlier.addsNoise)
        XCTAssertTrue(earlier.needsScript)

        var withoutNoise = earlier
        withoutNoise.addsNoise = false
        let saved = try JSONEncoder.totusProfiles.encode(withoutNoise)
        XCTAssertEqual(try JSONDecoder.totusProfiles.decode(TotusFingerprintSettings.self, from: saved), withoutNoise)
        XCTAssertFalse(withoutNoise.needsScript)
        withoutNoise.geolocation.mode = .fixed
        XCTAssertTrue(withoutNoise.needsScript)
    }

    func testValidTimeZone_isOnlyOneTheSystemKnows() {
        var settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 1, timeZone: "Europe/Paris")
        XCTAssertEqual(settings.validTimeZone, "Europe/Paris")
        settings.timeZone = "Mars/Olympus"
        XCTAssertNil(settings.validTimeZone)
        settings.timeZone = nil
        XCTAssertNil(settings.validTimeZone)
    }

    func testWebRTC_isOffWithAProxyWhateverTheMode() {
        let proxy = TotusProxySettings(kind: .http, host: "proxy.example", port: 8080)
        XCTAssertFalse(TotusProfile(name: "A", color: .red).blocksWebRTC)
        XCTAssertTrue(TotusProfile(name: "A", color: .red, proxy: proxy).blocksWebRTC)
        XCTAssertTrue(TotusProfile(name: "A", color: .red, webRTC: .off).blocksWebRTC)
        XCTAssertTrue(TotusProfile(name: "A", color: .red, proxy: proxy, webRTC: .allowed).blocksWebRTC)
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

    func testDuplicate_copiesTheFingerprintWithAnotherSeed() {
        let original = TotusProfile(name: "Work", color: .red, fingerprint: makeSettings(), webRTC: .allowed)
        var generator = SeededGenerator(seed: 4)
        let copy = original.duplicate(named: "Work 2", using: &generator)
        XCTAssertEqual(copy.webRTC, .allowed)
        XCTAssertEqual(copy.fingerprint?.templateID, original.fingerprint?.templateID)
        XCTAssertEqual(copy.fingerprint?.timeZone, original.fingerprint?.timeZone)
        XCTAssertNotEqual(copy.fingerprint?.seed, original.fingerprint?.seed)
        XCTAssertNil(TotusProfile(name: "Plain", color: .blue).duplicate(named: "Plain 2").fingerprint)
    }

    func testGeolocation_fixedNeedsCoordinatesOnEarth() {
        XCTAssertTrue(TotusGeolocationSetting(mode: .fixed, latitude: 31.2, longitude: 121.5).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 91, longitude: 0).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 0, longitude: 181).isValid)
        XCTAssertFalse(TotusGeolocationSetting(mode: .fixed, latitude: 0, longitude: 0, accuracy: 0).isValid)
        XCTAssertTrue(TotusGeolocationSetting(mode: .deny, latitude: 91).isValid)
    }

    // MARK: - Version 2 of the profile list

    func testAppMigrator_bringsAVersion1ListTo2KeepingItsProfiles() throws {
        let work = UUID()
        let version1 = Data("""
        {"version":1,"profiles":[{"id":"\(TotusProfile.defaultID.uuidString)","name":""},
         {"id":"\(work.uuidString)","name":"Work","color":"red","note":"n","createdAt":"2026-12-01T08:00:00Z",
          "proxy":{"kind":"https","host":"proxy.example","port":443,"hasCredential":true}}]}
        """.utf8)
        let migrator = TotusProfileListMigrator.app
        XCTAssertEqual(migrator.currentVersion, 2)

        let migrated = try migrator.migrate(version1, from: try migrator.version(of: version1))
        let list = try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: migrated)

        XCTAssertEqual(list.version, 2)
        let profile = try XCTUnwrap(list.profile(withID: work))
        XCTAssertEqual(profile.name, "Work")
        XCTAssertEqual(profile.color, .red)
        let proxy = TotusProxySettings(kind: .https, host: "proxy.example", port: 443, hasCredential: true)
        XCTAssertEqual(profile.proxy, proxy)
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

        XCTAssertEqual(list.version, 2)
        let backup = directory.appendingPathComponent("profiles-v1-1800000000.json")
        XCTAssertTrue(try Data(contentsOf: backup) == original)
    }

    // MARK: - Export, import and editor

    @MainActor
    func testExportFile_keepsTheFingerprintAndReadsOldFilesWithoutIt() throws {
        let entry = TotusProfileExportFile.Entry(name: "Work",
                                                 color: .red,
                                                 note: "",
                                                 proxy: nil,
                                                 fingerprint: makeSettings(),
                                                 webRTC: .off,
                                                 cookies: nil)
        let file = TotusProfileExportFile(exportedAt: Date(timeIntervalSince1970: 1_800_000_000), profiles: [entry])
        XCTAssertEqual(file.version, 2)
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
        var draft = TotusProfileDraft(profile: nil, credential: nil, newFingerprint: settings)
        draft.name = "New"
        draft.webRTC = .allowed
        XCTAssertEqual(draft.profile().fingerprint, settings)
        XCTAssertEqual(draft.profile().webRTC, .allowed)

        let saved = TotusProfile(name: "Old", color: .blue, webRTC: .off)
        let edit = TotusProfileDraft(profile: saved, credential: nil, newFingerprint: settings)
        XCTAssertNil(edit.profile().fingerprint, "Editing does not turn fingerprinting on")
        XCTAssertEqual(edit.profile().webRTC, .off)
    }

    // MARK: - Helpers

    private func makeSettings() -> TotusFingerprintSettings {
        TotusFingerprintSettings(templateID: "iphone-15",
                                 seed: 12345,
                                 timeZone: "Europe/London",
                                 geolocation: TotusGeolocationSetting(mode: .fixed, latitude: 51.5, longitude: -0.12))
    }
}

/// SplitMix64: the same numbers for the same seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}
