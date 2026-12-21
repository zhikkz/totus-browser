// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

final class TotusProfileTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusProfileTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        super.tearDown()
    }

    // MARK: - Model

    func testDefaultProfile_isWhatTabsWithoutAProfileBelongTo() {
        let list = TotusProfileList.initial
        XCTAssertEqual(list.profiles.count, 1)
        XCTAssertTrue(list.defaultProfile.isDefault)
        XCTAssertNil(list.defaultProfile.tabProfileID)
        XCTAssertEqual(list.profile(forTab: nil)?.id, TotusProfile.defaultID)
        XCTAssertEqual(TotusProfile.defaultID, TotusProfileRoutes.defaultProfileID)

        let work = TotusProfile(name: "Work", color: .blue)
        XCTAssertEqual(work.tabProfileID, work.id)
        XCTAssertNil(list.profile(forTab: work.id))
    }

    func testList_keepsTheDefaultProfileFirstAndOnce() throws {
        let work = TotusProfile(name: "Work", color: .blue)
        let renamedDefault = TotusProfile(id: TotusProfile.defaultID, name: "Mine", color: .green)
        var list = TotusProfileList(profiles: [work, renamedDefault, work])
        XCTAssertEqual(list.profiles.map(\.id), [TotusProfile.defaultID, work.id])
        XCTAssertEqual(list.defaultProfile.name, "Mine")

        XCTAssertNil(list.remove(TotusProfile.defaultID))
        XCTAssertEqual(list.remove(work.id), work)
        XCTAssertEqual(list.profiles.map(\.id), [TotusProfile.defaultID])

        let withoutDefault = TotusProfileList(profiles: [work])
        XCTAssertEqual(withoutDefault.profiles.map(\.id), [TotusProfile.defaultID, work.id])
    }

    func testList_savesAndReplacesProfiles() {
        var list = TotusProfileList.initial
        var work = TotusProfile(name: "Work", color: .blue)
        list.save(work)
        work.name = "Office"
        list.save(work)
        XCTAssertEqual(list.profiles.count, 2)
        XCTAssertEqual(list.profile(withID: work.id)?.name, "Office")
    }

    func testList_decodesAFileWithOnlyTheFieldsItNeeds() throws {
        let json = """
            {"profiles": [{"id": "\(TotusProfile.defaultID.uuidString)"},
                          {"id": "6E2B5F57-7D0B-4D7C-9C55-2F5E2A1C4B10", "color": "magenta", "future": 1}]}
            """
        let list = try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: Data(json.utf8))
        XCTAssertEqual(list.version, TotusProfileList.currentVersion)
        XCTAssertEqual(list.profiles.count, 2)
        let profile = try XCTUnwrap(list.profiles.last)
        XCTAssertEqual(profile.name, "")
        XCTAssertEqual(profile.color, .gray)
        XCTAssertTrue(profile.warnsOfFraudulentWebsites, "Profiles saved before the setting warn")
        XCTAssertFalse(profile.sharesBookmarks, "Profiles saved before the setting have their own bookmarks")
    }

    func testDuplicate_copiesTheSettingsButNotTheIdentity() {
        let original = TotusProfile(name: "Work", color: .red, note: "note", warnsOfFraudulentWebsites: false)
        let copy = original.duplicate(named: "Work 2")
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Work 2")
        XCTAssertEqual(copy.color, .red)
        XCTAssertEqual(copy.note, "note")
        XCTAssertFalse(copy.warnsOfFraudulentWebsites)
        XCTAssertFalse(copy.sharesBookmarks)
    }

    func testDuplicate_copiesTheBookmarksSettingOfProfilesOtherThanTheDefault() {
        let sharing = TotusProfile(name: "Work", color: .red, sharesBookmarks: true)
        XCTAssertTrue(sharing.duplicate(named: "Work 2").sharesBookmarks)

        var home = TotusProfile.makeDefault()
        home.sharesBookmarks = true
        XCTAssertFalse(home.duplicate(named: "Home 2").sharesBookmarks, "The default profile has its own bookmarks")
    }

    func testProfileJSON_hasNoUsernameOrPassword() throws {
        let list = TotusProfileList(profiles: [TotusProfile(name: "Work", color: .blue)])
        let json = String(decoding: try JSONEncoder.totusProfiles.encode(list), as: UTF8.self)
        XCTAssertFalse(json.contains("proxy"))
        XCTAssertFalse(json.lowercased().contains("password"))
        XCTAssertFalse(json.lowercased().contains("username"))
    }

    // MARK: - File store

    func testFileStore_withoutAFile_hasOnlyTheDefaultProfile() throws {
        let store = TotusProfileFileStore(directory: directory)
        XCTAssertEqual(try store.load(), .initial)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertEqual(try store.load(), .initial)
        try Data().write(to: directory.appendingPathComponent("profiles-unreadable-1.json"))
        XCTAssertThrowsError(try store.load())
    }

    func testFileStore_savesAndLoads() throws {
        let store = TotusProfileFileStore(directory: directory)
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let list = TotusProfileList(profiles: [TotusProfile(name: "Work", color: .teal, createdAt: created)])
        try store.save(list)
        XCTAssertEqual(try store.load(), list)
    }

    func testFileStore_rejectsCorruptionAcrossLaunchesAndPreservesTheOriginal() throws {
        let store = TotusProfileFileStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let home = #"{"id":"\#(TotusProfile.defaultID.uuidString)"}"#
        for input in ["not json", "{}", #"{"profiles":[]}"#, #"{"profiles":[{"id":"\#(UUID())"}]}"#,
                      #"{"profiles":[\#(home),\#(home)]}"#, #"{"version":99,"profiles":[\#(home)]}"#] {
            let data = Data(input.utf8)
            try data.write(to: store.fileURL)
            XCTAssertThrowsError(try store.load())
            XCTAssertThrowsError(try TotusProfileFileStore(directory: directory).load())
            XCTAssertTrue(try Data(contentsOf: store.fileURL) == data)
        }
    }

    func testFileStore_aListFromANewerVersion_isReportedAndKeptAsItIs() throws {
        let store = TotusProfileFileStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = TotusProfileList.currentVersion + 1
        let data = Data(#"{"version":\#(newer),"profiles":[{"id":"\#(TotusProfile.defaultID.uuidString)"}]}"#.utf8)
        try data.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? TotusProfileListError, .newerVersion(newer))
        }
        XCTAssertTrue(try Data(contentsOf: store.fileURL) == data)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files, [store.fileURL.lastPathComponent])
    }

    func testFileStore_bringsAnOlderListUpToDateAfterKeepingTheOriginal() throws {
        let toVersion2: TotusProfileListMigrator.Step = { data in
            try Self.rewrite(data) { list in
                list["version"] = 2
                list["profiles"] = (list["profiles"] as? [[String: Any]])?.map { profile in
                    profile.merging(["note": "from version 1"]) { _, new in new }
                }
            }
        }
        let toVersion3: TotusProfileListMigrator.Step = { data in try Self.rewrite(data) { $0["version"] = 3 } }
        let migrator = TotusProfileListMigrator(currentVersion: 3, steps: [1: toVersion2, 2: toVersion3])
        let store = TotusProfileFileStore(directory: directory,
                                          migrator: migrator,
                                          now: { Date(timeIntervalSince1970: 1_800_000_000) })
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Data(#"{"version":1,"profiles":[{"id":"\#(TotusProfile.defaultID.uuidString)"}]}"#.utf8)
        try original.write(to: store.fileURL)

        let list = try store.load()
        XCTAssertEqual(list.version, 3)
        XCTAssertEqual(list.defaultProfile.note, "from version 1")
        let backup = directory.appendingPathComponent("profiles-v1-1800000000.json")
        XCTAssertTrue(try Data(contentsOf: backup) == original)
        XCTAssertEqual(try store.load(), list, "The list was saved in the new format")
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, 2, "An up-to-date list is not backed up again")
    }

    func testFileStore_anOlderListItCannotBringUpToDate_isUnreadableAndUntouched() throws {
        let store = TotusProfileFileStore(directory: directory,
                                          migrator: TotusProfileListMigrator(currentVersion: 3, steps: [2: { $0 }]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Data(#"{"version":1,"profiles":[{"id":"\#(TotusProfile.defaultID.uuidString)"}]}"#.utf8)
        try original.write(to: store.fileURL)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? TotusProfileListError, .unknownVersion(1))
        }
        XCTAssertTrue(try Data(contentsOf: store.fileURL) == original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
    }

    func testAppMigrator_migratesAVersionlessListAndRejectsUnknownVersions() throws {
        let migrator = TotusProfileListMigrator.app
        XCTAssertEqual(migrator.currentVersion, TotusProfileList.currentVersion)
        XCTAssertEqual(try migrator.version(of: Data(#"{"profiles":[]}"#.utf8)), 1)
        XCTAssertThrowsError(try migrator.version(of: Data("[]".utf8)))
        XCTAssertThrowsError(try migrator.migrate(Data(#"{"version":0}"#.utf8), from: 0))
    }

    func testFileStore_movesAnUnreadableListAsideAndFindsTheProfilesWithData() throws {
        let store = TotusProfileFileStore(directory: directory, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        XCTAssertEqual(try store.profileIDsWithData(), [])
        let profileID = UUID()
        try FileManager.default.createDirectory(at: try XCTUnwrap(store.dataDirectory(for: profileID)),
                                                withIntermediateDirectories: true)
        let broken = Data("{".utf8)
        try broken.write(to: store.fileURL)
        XCTAssertEqual(try store.profileIDsWithData(), [profileID])

        try store.moveListAside()
        try store.moveListAside()
        let aside = directory.appendingPathComponent("profiles-unreadable-1800000000.json")
        XCTAssertTrue(try Data(contentsOf: aside) == broken)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
        try store.save(.initial)
        XCTAssertEqual(try store.load(), .initial)
    }

    func testFileStore_keepsEachProfilesDataApart() throws {
        let store = TotusProfileFileStore(directory: directory)
        XCTAssertNil(store.dataDirectory(for: TotusProfile.defaultID))
        let id = UUID()
        let dataDirectory = try XCTUnwrap(store.dataDirectory(for: id))
        XCTAssertEqual(dataDirectory.lastPathComponent, id.uuidString)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try Data().write(to: dataDirectory.appendingPathComponent("places.db"))

        try store.removeData(for: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDirectory.path))
        XCTAssertNoThrow(try store.removeData(for: id))
    }

    func testRoutes_unknownProfilesCannotConnect() {
        let routes = TotusProfileRoutes()
        let id = UUID()
        XCTAssertFalse(routes.isAvailable(nil))
        XCTAssertFalse(routes.isAvailable(id))

        routes.setAvailable(true, forProfile: nil)
        XCTAssertTrue(routes.isAvailable(nil))
        XCTAssertTrue(routes.isAvailable(routes.activeProfileID))

        routes.activeProfileID = id
        XCTAssertEqual(routes.activeProfileID, id)
        XCTAssertFalse(routes.isAvailable(routes.activeProfileID))
        let configuration = URLSessionConfiguration.ephemeral
        XCTAssertEqual(routes.configure(configuration, forProfile: routes.profileID(inWindow: nil)).profileID, id)
        XCTAssertEqual(configuration.proxyConfigurations.count, 1)

        routes.removeProfile(id)
        XCTAssertFalse(routes.isAvailable(id))
        routes.activeProfileID = nil
        XCTAssertNil(routes.activeProfileID)
        let defaultConfiguration = URLSessionConfiguration.ephemeral
        XCTAssertNil(routes.configure(defaultConfiguration, forProfile: routes.profileID(inWindow: nil)).profileID)
        XCTAssertTrue(defaultConfiguration.proxyConfigurations.isEmpty)
    }

    /// Rewrites a saved list as a JSON object, as a migration step would.
    private static func rewrite(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }
}
