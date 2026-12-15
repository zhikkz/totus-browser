// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

/// Version 2 of the profile list against lists as M3 (0.1.0-alpha.1 to the M3 merge) wrote them, and M3 reading
/// a version 2 list.
final class TotusProfileListVersion2Tests: XCTestCase {
    private static let work = UUID(uuidString: "3F2A9C1E-7B4D-4E8A-9D61-2C5B8E0F4A73")!
    private static let home = UUID(uuidString: "B6E04D2A-15C9-4F37-8A2E-6D9C3B1F0E58")!
    private static let changeID = UUID(uuidString: "9A0E2B4C-6D8F-4A1B-9C3D-5E7F8A9B0C1D")!
    private static let migratedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private var directory: URL!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusProfileListVersion2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try await super.tearDown()
    }

    // MARK: - Lists M3 wrote

    func testFileStore_migratesTheListsM3Wrote_withAndWithoutAPasswordChange() throws {
        for changeID in [Self.changeID, nil] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let original = Self.m3List(credentialChangeID: changeID)
            let store = makeStore()
            try original.write(to: store.fileURL)

            let list = try store.load()

            XCTAssertEqual(list.version, 2)
            XCTAssertEqual(list.credentialChangeID, changeID)
            XCTAssertEqual(list.profiles.map(\.id), [TotusProfile.defaultID, Self.work, Self.home])
            let defaultProfile = list.defaultProfile
            XCTAssertEqual(defaultProfile.proxy, TotusProxySettings(kind: .socks5, host: "127.0.0.1", port: 1080))
            let work = try XCTUnwrap(list.profile(withID: Self.work))
            XCTAssertEqual(work.name, "Work")
            XCTAssertEqual(work.color, .blue)
            XCTAssertEqual(work.note, "office proxy")
            XCTAssertEqual(work.proxy,
                           TotusProxySettings(kind: .https, host: "proxy.example", port: 443, hasCredential: true))
            XCTAssertTrue(work.sharesBookmarks)
            XCTAssertFalse(work.warnsOfFraudulentWebsites)
            XCTAssertEqual(work.createdAt, Date(timeIntervalSince1970: 1_797_067_800))
            let home = try XCTUnwrap(list.profile(withID: Self.home))
            XCTAssertNil(home.proxy)
            XCTAssertTrue(home.warnsOfFraudulentWebsites)

            for profile in list.profiles {
                XCTAssertNil(profile.fingerprint, "A migrated profile has no fingerprint")
                XCTAssertFalse(profile.usesFingerprint)
                XCTAssertEqual(profile.webRTC, .allowed)
            }
            XCTAssertTrue(defaultProfile.blocksWebRTC)
            XCTAssertTrue(work.blocksWebRTC)
            XCTAssertFalse(home.blocksWebRTC)

            let backup = directory.appendingPathComponent("profiles-v1-1800000000.json")
            XCTAssertTrue(try Data(contentsOf: backup) == original, "The backup is M3's file as it was")
            XCTAssertEqual(try makeStore().load(), list, "The migrated list was saved")
            try assertKeepsEveryValue(of: original, in: Data(contentsOf: store.fileURL))
        }
    }

    func testLoad_ofAMigratedList_keepsAPasswordChangeM3CommittedAndUndoesOneItDidNot() throws {
        let old = TotusProxyCredential(username: "user", password: "old")
        let new = TotusProxyCredential(username: "user", password: "new")
        for (transactionID, expected) in [(Self.changeID, new), (UUID(), old)] {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let store = makeStore()
            try Self.m3List(credentialChangeID: Self.changeID).write(to: store.fileURL)
            let credentials = TotusMemoryProxyCredentialStore()
            credentials.credentials[Self.work] = new
            credentials.undo = TotusCredentialUndo(transactionID: transactionID, profileID: Self.work, previous: old)

            let list = try store.load(recovering: credentials)

            XCTAssertEqual(list.version, 2)
            XCTAssertEqual(credentials.credentials[Self.work], expected)
            XCTAssertNil(credentials.undo)
        }
    }

    // MARK: - M3 reading version 2

    func testM3_readingAVersion2List_asksForTheNewVersionAndLeavesTheListAlone() throws {
        var work = TotusProfile(id: Self.work, name: "Work", color: .blue, webRTC: .off)
        work.fingerprint = TotusFingerprintSettings(templateID: "iphone-16", seed: 7)
        try makeStore().save(TotusProfileList(profiles: [work]))
        let written = try Data(contentsOf: makeStore().fileURL)
        // M3's store: version 1 and no migration steps.
        let m3 = TotusProfileFileStore(directory: directory,
                                       migrator: TotusProfileListMigrator(currentVersion: 1, steps: [:]))

        XCTAssertThrowsError(try m3.load()) { error in
            XCTAssertEqual(error as? TotusProfileListError, .newerVersion(2))
            let state = TotusProfileListState.failed(with: error, protectedDataAvailable: true)
            XCTAssertEqual(state, .newerVersion)
            let prompt = TotusProfileListPrompt(state: state)
            XCTAssertEqual(prompt?.message, TotusStrings.ProfileList.newerVersion)
            XCTAssertEqual(prompt?.actions, [.retry], "No reset, which would delete the newer version's data")
        }
        XCTAssertTrue(try Data(contentsOf: m3.fileURL) == written)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path),
                       [TotusProfileFileStore.fileName])
        XCTAssertEqual(try makeStore().load().profile(withID: Self.work)?.fingerprint, work.fingerprint)
    }

    // MARK: - Helpers

    private func makeStore() -> TotusProfileFileStore {
        TotusProfileFileStore(directory: directory, now: { Self.migratedAt })
    }

    /// Every value of every profile in `original` is in `migrated` unchanged.
    private func assertKeepsEveryValue(of original: Data,
                                       in migrated: Data,
                                       file: StaticString = #filePath,
                                       line: UInt = #line) throws {
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: migrated) as? [String: Any])
        XCTAssertEqual(after["credentialChangeID"] as? String,
                       before["credentialChangeID"] as? String,
                       file: file,
                       line: line)
        let oldProfiles = try XCTUnwrap(before["profiles"] as? [[String: Any]])
        let newProfiles = try XCTUnwrap(after["profiles"] as? [[String: Any]])
        XCTAssertEqual(oldProfiles.count, newProfiles.count, file: file, line: line)
        for (old, new) in zip(oldProfiles, newProfiles) {
            for (key, value) in old {
                XCTAssertEqual(new[key] as? NSObject, value as? NSObject, "\(key) changed", file: file, line: line)
            }
        }
    }

    /// A list as M3 saved it: `JSONEncoder.totusProfiles` (pretty printed, sorted keys, ISO 8601 dates), version 1,
    /// with no fingerprint or WebRTC fields, and `credentialChangeID` once a proxy password was saved.
    private static func m3List(credentialChangeID: UUID?) -> Data {
        let changeLine = credentialChangeID.map { "  \"credentialChangeID\" : \"\($0.uuidString)\",\n" } ?? ""
        return Data("""
        {
        \(changeLine)  "profiles" : [
            {
              "color" : "gray",
              "createdAt" : "1970-01-01T00:00:00Z",
              "id" : "\(TotusProfile.defaultID.uuidString)",
              "name" : "",
              "note" : "",
              "proxy" : {
                "hasCredential" : false,
                "host" : "127.0.0.1",
                "kind" : "socks5",
                "port" : 1080
              },
              "sharesBookmarks" : false,
              "warnsOfFraudulentWebsites" : true
            },
            {
              "color" : "blue",
              "createdAt" : "2026-12-12T09:30:00Z",
              "id" : "\(work.uuidString)",
              "name" : "Work",
              "note" : "office proxy",
              "proxy" : {
                "hasCredential" : true,
                "host" : "proxy.example",
                "kind" : "https",
                "port" : 443
              },
              "sharesBookmarks" : true,
              "warnsOfFraudulentWebsites" : false
            },
            {
              "color" : "green",
              "createdAt" : "2026-12-13T18:05:00Z",
              "id" : "\(home.uuidString)",
              "name" : "Home",
              "note" : "",
              "sharesBookmarks" : false,
              "warnsOfFraudulentWebsites" : true
            }
          ],
          "version" : 1
        }
        """.utf8)
    }
}
