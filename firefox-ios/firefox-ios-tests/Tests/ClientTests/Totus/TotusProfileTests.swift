// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Network
import Security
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
        XCTAssertEqual(TotusProfile.defaultID, TotusProxyRoutes.defaultProfileID)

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
        XCTAssertNil(profile.proxy)
        XCTAssertTrue(profile.warnsOfFraudulentWebsites, "Profiles saved before the setting warn")
        XCTAssertFalse(profile.sharesBookmarks, "Profiles saved before the setting have their own bookmarks")
    }

    func testDuplicate_copiesTheSettingsButNotTheIdentity() {
        let proxy = TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080, hasCredential: true)
        let original = TotusProfile(name: "Work", color: .red, note: "note", proxy: proxy, warnsOfFraudulentWebsites: false)
        let copy = original.duplicate(named: "Work 2")
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Work 2")
        XCTAssertEqual(copy.color, .red)
        XCTAssertEqual(copy.note, "note")
        XCTAssertEqual(copy.proxy, proxy)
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

    func testProxySettings_validation() {
        XCTAssertTrue(TotusProxySettings(kind: .http, host: "proxy.example", port: 8080).isValid)
        XCTAssertTrue(TotusProxySettings(kind: .socks5, host: " 10.0.0.1 ", port: 1080).isValid)
        XCTAssertTrue(TotusProxySettings(kind: .https, host: "[::1]", port: 443).isValid)
        XCTAssertEqual(TotusProxySettings(kind: .https, host: "[::1]", port: 443).normalizedHost, "::1")
        XCTAssertFalse(TotusProxySettings(kind: .http, host: "", port: 8080).isValid)
        XCTAssertFalse(TotusProxySettings(kind: .http, host: "proxy example", port: 8080).isValid)
        XCTAssertFalse(TotusProxySettings(kind: .http, host: "http://proxy.example", port: 8080).isValid)
        XCTAssertFalse(TotusProxySettings(kind: .http, host: "proxy.example", port: 0).isValid)
    }

    func testProfileJSON_hasNoUsernameOrPassword() throws {
        let proxy = TotusProxySettings(kind: .http, host: "proxy.example", port: 3128, hasCredential: true)
        let list = TotusProfileList(profiles: [TotusProfile(name: "Work", color: .blue, proxy: proxy)])
        let json = String(decoding: try JSONEncoder.totusProfiles.encode(list), as: UTF8.self)
        XCTAssertTrue(json.contains("\"hasCredential\" : true"))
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
        let proxy = TotusProxySettings(kind: .https, host: "proxy.example", port: 443)
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let list = TotusProfileList(profiles: [TotusProfile(name: "Work", color: .teal, proxy: proxy, createdAt: created)])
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

    func testAppMigrator_readsAVersionlessListAsCurrentAndRejectsUnknownVersions() throws {
        let migrator = TotusProfileListMigrator.app
        XCTAssertEqual(migrator.currentVersion, TotusProfileList.currentVersion)
        XCTAssertEqual(try migrator.version(of: Data(#"{"profiles":[]}"#.utf8)), TotusProfileList.currentVersion)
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

    func testFileStore_committedCredentialSurvivesInterruptedCleanup() throws {
        let store = TotusProfileFileStore(directory: directory)
        let credentials = TotusMemoryProxyCredentialStore()
        var home = TotusProfile.makeDefault()
        home.proxy = TotusProxySettings(kind: .http, host: "proxy.example", port: 8080, hasCredential: true)
        let original = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        let next = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        credentials.credentials[home.id] = original
        credentials.failsToClearUndo = true
        let list = TotusProfileList(profiles: [home])
        try store.save(list)
        let saved = try store.save(list, setting: next, for: home.id, credentials: credentials)
        XCTAssertNotNil(saved.credentialChangeID)
        XCTAssertEqual(credentials.undo?.transactionID, saved.credentialChangeID)
        let json = String(decoding: try Data(contentsOf: store.fileURL), as: UTF8.self)
        for field in [original.username, original.password, next.username, next.password] {
            XCTAssertFalse(json.contains(field))
        }

        credentials.failsToClearUndo = false
        let restarted = TotusProfileFileStore(directory: directory)
        XCTAssertEqual(try restarted.load(recovering: credentials), saved)
        XCTAssertTrue(credentials.credentials[home.id] == next)
        XCTAssertTrue(credentials.undo == nil)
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

    // MARK: - Keychain

    func testKeychain_failedUpdateKeepsTheOriginalItem() throws {
        var store = TotusKeychainProxyCredentialStore(service: "totus.test.\(UUID().uuidString)")
        let id = UUID()
        defer { try? store.setCredential(nil, for: id) }
        let original = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        try store.setCredential(original, for: id)
        store.updateItem = { _, _ in errSecInteractionNotAllowed }
        let next = TotusProxyCredential(username: UUID().uuidString, password: UUID().uuidString)
        XCTAssertThrowsError(try store.setCredential(next, for: id)) { error in
            XCTAssertEqual(error as? TotusProxyCredentialError, .keychain(errSecInteractionNotAllowed))
        }
        XCTAssertTrue(try store.credential(for: id) == original)
        let missing = UUID()
        defer { try? store.setCredential(nil, for: missing) }
        XCTAssertThrowsError(try store.setCredential(next, for: missing))
        XCTAssertTrue(try store.credential(for: missing) == nil)
    }

    func testKeychain_savesReplacesAndDeletesACredential() throws {
        let store = TotusKeychainProxyCredentialStore(service: "totus.proxy-credential.test.\(UUID().uuidString)")
        let id = UUID()
        defer { try? store.setCredential(nil, for: id) }
        XCTAssertNil(try store.credential(for: id))

        try store.setCredential(TotusProxyCredential(username: "user", password: "first"), for: id)
        XCTAssertEqual(try store.credential(for: id), TotusProxyCredential(username: "user", password: "first"))
        try store.setCredential(TotusProxyCredential(username: "user", password: "second"), for: id)
        XCTAssertEqual(try store.credential(for: id)?.password, "second")
        XCTAssertNil(try store.credential(for: UUID()))

        try store.setCredential(nil, for: id)
        XCTAssertNil(try store.credential(for: id))
    }

    func testKeychain_removeAll_deletesEveryCredentialAndThePendingChange() throws {
        let store = TotusKeychainProxyCredentialStore(service: "totus.proxy-credential.test.\(UUID().uuidString)")
        let first = UUID()
        let second = UUID()
        defer { try? store.removeAll() }
        try store.setCredential(TotusProxyCredential(username: "a", password: "1"), for: first)
        try store.setCredential(TotusProxyCredential(username: "b", password: "2"), for: second)
        try store.setUndoRecord(TotusCredentialUndo(transactionID: UUID(), profileID: first, previous: nil))

        try store.removeAll()
        XCTAssertNil(try store.credential(for: first))
        XCTAssertNil(try store.credential(for: second))
        XCTAssertNil(try store.undoRecord())
        XCTAssertNoThrow(try store.removeAll())
    }

    // MARK: - Proxy configurations

    func testRoute_followsTheProfilesProxyAndCredential() {
        let credentials = TotusMemoryProxyCredentialStore()
        var profile = TotusProfile(name: "Work", color: .blue)
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials), .direct)

        let proxy = TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080)
        profile.proxy = proxy
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials), .proxy(proxy))

        profile.proxy?.hasCredential = true
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials), .blocked)
        credentials.credentials[profile.id] = TotusProxyCredential(username: "user", password: "secret")
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials),
                       .proxy(TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080, hasCredential: true)))
        credentials.failsToRead = true
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials), .blocked)

        profile.proxy = TotusProxySettings(kind: .http, host: "", port: 8080)
        XCTAssertEqual(TotusProxyConfigurations.route(for: profile, credentials: credentials), .blocked)
    }

    func testConfigurations_neverFallBackToADirectConnection() {
        XCTAssertTrue(TotusProxyConfigurations.configurations(for: .direct, credential: nil).isEmpty)
        let routes: [TotusProxyRoute] = [
            .blocked,
            .proxy(TotusProxySettings(kind: .http, host: "proxy.example", port: 3128)),
            .proxy(TotusProxySettings(kind: .https, host: "proxy.example", port: 443)),
            .proxy(TotusProxySettings(kind: .socks5, host: "10.0.0.1", port: 1080)),
            .proxy(TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080, hasCredential: true)),
        ]
        for route in routes {
            let configurations = TotusProxyConfigurations.configurations(for: route, credential: nil)
            XCTAssertEqual(configurations.count, 1, "\(route)")
            XCTAssertEqual(configurations.map(\.allowFailover), [false], "\(route)")
        }
    }

    func testRoutes_unknownProfilesCannotConnect() {
        let routes = TotusProxyRoutes()
        let id = UUID()
        XCTAssertEqual(routes.configurations(forProfile: nil).map(\.allowFailover), [false])
        XCTAssertEqual(routes.configurations(forProfile: id).map(\.allowFailover), [false])

        routes.setConfigurations([], forProfile: nil)
        XCTAssertTrue(routes.configurations(forProfile: nil).isEmpty)
        XCTAssertTrue(routes.activeConfigurations.isEmpty)

        routes.setConfigurations([TotusProxyRoutes.unreachable], forProfile: id)
        routes.activeProfileID = id
        XCTAssertEqual(routes.activeProfileID, id)
        XCTAssertEqual(routes.activeConfigurations.count, 1)
        let configuration = URLSessionConfiguration.ephemeral
        XCTAssertEqual(routes.configure(configuration, forProfile: routes.profileID(inWindow: nil)).profileID, id)
        XCTAssertEqual(configuration.proxyConfigurations.count, 1)

        routes.removeProfile(id)
        XCTAssertEqual(routes.configurations(forProfile: id).map(\.allowFailover), [false])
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
