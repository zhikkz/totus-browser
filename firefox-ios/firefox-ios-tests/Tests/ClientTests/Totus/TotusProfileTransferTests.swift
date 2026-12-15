// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusProfileTransferTests: XCTestCase {
    private static let credential = TotusProxyCredential(username: "proxy-user", password: "proxy-secret")
    private static let exportedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private var credentials: TotusMemoryProxyCredentialStore!
    private var store: TotusMemoryProfileStore!
    private var cookies: TotusMemoryCookieStore!
    private var notificationCenter: NotificationCenter!
    private var manager: TotusProfileManager!

    override func setUp() async throws {
        try await super.setUp()
        credentials = TotusMemoryProxyCredentialStore()
        store = TotusMemoryProfileStore()
        cookies = TotusMemoryCookieStore()
        notificationCenter = NotificationCenter()
        manager = TotusProfileManager(
            credentials: credentials,
            routes: TotusProxyRoutes(),
            dataStores: TotusWebsiteDataStores(makePersistentStore: { _ in .nonPersistent() },
                                               makeDefaultStore: { .nonPersistent() },
                                               removePersistentStore: { _ in }),
            libraries: TotusProfileLibraries(),
            libraryStores: TotusProfileLibraryStores(notificationCenter: NotificationCenter()),
            notificationCenter: notificationCenter,
            logger: MockLogger(),
            tabHosts: { [] }
        )
    }

    override func tearDown() async throws {
        credentials = nil
        store = nil
        cookies = nil
        notificationCenter = nil
        manager = nil
        try await super.tearDown()
    }

    func testExport_leavesOutProxyPasswordsAndCookiesUnlessAsked() async throws {
        let work = makeWorkProfile()
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        cookies.byProfile[work.id] = try [makeCookie(name: "session", value: "cookie-secret")]

        let file = await makeTransfer().export([TotusProfile.defaultID, work.id],
                                               includingCookies: false,
                                               exportedAt: Self.exportedAt)

        XCTAssertEqual(file.format, TotusProfileExportFile.formatName)
        XCTAssertEqual(file.version, TotusProfileExportFile.currentVersion)
        XCTAssertEqual(file.exportedAt, Self.exportedAt)
        XCTAssertEqual(file.profiles.map(\.name), [TotusStrings.Profiles.defaultName, "Work"])
        let expectedProxy = TotusProfileExportFile.Proxy(kind: .socks5,
                                                         host: "proxy.example",
                                                         port: 1080,
                                                         needsCredential: true)
        XCTAssertEqual(file.profiles[1].proxy, expectedProxy)
        XCTAssertNil(file.profiles[1].cookies)
        let json = try exportedJSON(file)
        XCTAssertFalse(json.contains(Self.credential.username))
        XCTAssertFalse(json.contains(Self.credential.password))
        XCTAssertFalse(json.contains("cookie-secret"))
        XCTAssertFalse(json.contains(work.id.uuidString), "Profile IDs stay on this device")
    }

    func testExport_withCookies_keepsEachProfilesOwnCookies() async throws {
        let work = makeWorkProfile()
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let session = try makeCookie(name: "session", value: "cookie-secret", sameSite: .sameSiteStrict)
        cookies.byProfile[work.id] = [session]
        cookies.byProfile[TotusProfile.defaultID] = try [makeCookie(name: "other", value: "1")]

        let file = await makeTransfer().export([work.id], includingCookies: true)

        XCTAssertEqual(file.profiles.count, 1)
        XCTAssertEqual(file.profiles[0].cookies, [TotusExportedCookie(session)])
        XCTAssertFalse(try exportedJSON(file).contains(Self.credential.password))
    }

    func testExport_keepsTheBookmarksSettingButNoBookmarks() async throws {
        var work = makeWorkProfile()
        work.sharesBookmarks = true
        let separate = TotusProfile(name: "Separate", color: .blue)
        store.list = TotusProfileList(profiles: [work, separate])
        manager.start(store: store)

        let file = await makeTransfer().export([TotusProfile.defaultID, work.id, separate.id], includingCookies: false)

        XCTAssertEqual(file.profiles.map(\.sharesBookmarks), [false, true, false])
        let json = try exportedJSON(file)
        XCTAssertFalse(json.contains("bookmarks\""), "An export holds no bookmarks: \(json)")
    }

    func testImport_keepsTheBookmarksSetting() async throws {
        manager.start(store: store)
        let file = TotusProfileExportFile(exportedAt: Self.exportedAt, profiles: [
            TotusProfileExportFile.Entry(name: "Shared",
                                         color: .red,
                                         note: "",
                                         proxy: nil,
                                         sharesBookmarks: true,
                                         cookies: nil),
            TotusProfileExportFile.Entry(name: "Separate", color: .blue, note: "", proxy: nil, cookies: nil),
        ])

        _ = try await makeTransfer().importProfiles(from: file, now: Self.exportedAt)

        XCTAssertEqual(manager.profiles.dropFirst().map(\.name), ["Shared", "Separate"])
        XCTAssertEqual(manager.profiles.map(\.sharesBookmarks), [false, true, false])
    }

    func testCookie_keepsItsAttributes() throws {
        // Within 400 days: the system shortens a cookie's life to that.
        let expires = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 30 * 86_400).rounded())
        let cookie = try makeCookie(name: "id", value: "v", expires: expires, sameSite: .sameSiteLax)
        let exported = TotusExportedCookie(cookie)

        XCTAssertEqual(exported.sameSite, "lax")
        XCTAssertTrue(exported.isSecure)
        XCTAssertTrue(exported.isHTTPOnly)
        let restored = try XCTUnwrap(exported.httpCookie)
        XCTAssertEqual(restored.name, "id")
        XCTAssertEqual(restored.value, "v")
        XCTAssertEqual(restored.domain, cookie.domain)
        XCTAssertEqual(restored.path, "/")
        XCTAssertEqual(restored.expiresDate, expires)
        XCTAssertTrue(restored.isSecure)
        XCTAssertTrue(restored.isHTTPOnly)
        XCTAssertEqual(restored.sameSitePolicy, .sameSiteLax)
    }

    func testRead_acceptsOnlyProfileExportsThisVersionKnows() throws {
        let file = TotusProfileExportFile(exportedAt: Self.exportedAt, profiles: [])
        let data = try JSONEncoder.totusProfiles.encode(file)
        XCTAssertEqual(try TotusProfileTransfer.read(data), file)

        XCTAssertThrowsError(try TotusProfileTransfer.read(Data("{}".utf8))) { error in
            XCTAssertEqual(error as? TotusProfileImportError, .notAProfileFile)
        }
        var other = file
        other.format = "something.else"
        XCTAssertThrowsError(try TotusProfileTransfer.read(try JSONEncoder.totusProfiles.encode(other))) { error in
            XCTAssertEqual(error as? TotusProfileImportError, .notAProfileFile)
        }
        var newer = file
        newer.version = TotusProfileExportFile.currentVersion + 1
        XCTAssertThrowsError(try TotusProfileTransfer.read(try JSONEncoder.totusProfiles.encode(newer))) { error in
            XCTAssertEqual(error as? TotusProfileImportError, .newerVersion)
        }
    }

    func testRead_givesUnknownColorsGray() throws {
        let json = """
        {"format": "totus.profiles", "version": 1, "exportedAt": "2027-01-15T08:00:00Z",
         "profiles": [{"name": "Work", "color": "ultraviolet"}]}
        """
        let file = try TotusProfileTransfer.read(Data(json.utf8))
        XCTAssertEqual(file.profiles.first?.color, .gray)
        XCTAssertEqual(file.profiles.first?.note, "")
        XCTAssertEqual(file.profiles.first?.warnsOfFraudulentWebsites, true)
        XCTAssertEqual(file.profiles.first?.sharesBookmarks, false)
    }

    func testImport_addsNewProfilesWithTheirCookiesAndNoPassword() async throws {
        manager.start(store: store)
        let session = try makeCookie(name: "session", value: "abc")
        let file = TotusProfileExportFile(exportedAt: Self.exportedAt, profiles: [
            TotusProfileExportFile.Entry(name: "Default", color: .gray, note: "", proxy: nil, cookies: nil),
            TotusProfileExportFile.Entry(
                name: " Work ",
                color: .red,
                note: "n",
                proxy: TotusProfileExportFile.Proxy(kind: .socks5,
                                                    host: "proxy.example",
                                                    port: 1080,
                                                    needsCredential: true),
                warnsOfFraudulentWebsites: false,
                cookies: [TotusExportedCookie(session)]
            ),
        ])

        let summary = try await makeTransfer().importProfiles(from: file, now: Self.exportedAt)

        XCTAssertEqual(summary.credentialsToEnter, 1)
        XCTAssertEqual(summary.profiles.map(\.name), ["Default", "Work"])
        XCTAssertEqual(manager.profiles.count, 3, "The default profile stays as it was")
        XCTAssertEqual(manager.profiles[0], .makeDefault())
        let work = try XCTUnwrap(manager.profiles.last)
        XCTAssertFalse(work.isDefault)
        XCTAssertEqual(work.color, .red)
        XCTAssertEqual(work.note, "n")
        XCTAssertEqual(work.createdAt, Self.exportedAt)
        XCTAssertEqual(work.proxy, TotusProxySettings(kind: .socks5, host: "proxy.example", port: 1080))
        XCTAssertFalse(work.warnsOfFraudulentWebsites)
        XCTAssertNil(credentials.credentials[work.id])
        XCTAssertEqual(cookies.byProfile[work.id]?.map(\.value), ["abc"])
        XCTAssertNil(cookies.byProfile[summary.profiles[0].id])
    }

    func testModel_exportsAndImportsThroughTheFilePanels() async throws {
        let work = makeWorkProfile()
        store.list = TotusProfileList(profiles: [work])
        manager.start(store: store)
        let model = TotusProfilesModel(manager: manager,
                                       transfer: makeTransfer(),
                                       notificationCenter: notificationCenter) { _, _ in }

        model.startExport()
        var options = try XCTUnwrap(model.exporting)
        XCTAssertEqual(options.profileIDs, [TotusProfile.defaultID, work.id])
        XCTAssertFalse(options.includesCookies)
        options.profileIDs = [work.id]
        await model.export(options)
        let document = try XCTUnwrap(model.exportDocument)
        XCTAssertNotNil(model.exporting, "The sheet stays until the file is saved")
        model.exportWasCancelled()
        XCTAssertNil(model.exportDocument)
        XCTAssertNotNil(model.exporting)
        model.exportDidFinish(.success(URL(fileURLWithPath: "/tmp/totus-profiles.json")))
        XCTAssertNil(model.exporting)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try document.data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await model.importFile(at: url)
        XCTAssertEqual(model.importMessage, TotusProfilesModel.importMessage(
            for: TotusProfileImportSummary(profiles: [work], credentialsToEnter: 1)
        ))
        XCTAssertEqual(model.profiles.map(\.name), ["", "Work", "Work"])

        try Data("not json".utf8).write(to: url)
        await model.importFile(at: url)
        XCTAssertEqual(model.failure, TotusStrings.Profiles.Import.notAProfileFile)
    }

    func testImportMessage_mentionsPasswordsOnlyWhenNeeded() {
        let profile = TotusProfile(name: "Work", color: .blue)
        let count = String(format: TotusStrings.Profiles.Import.count, 1)
        let withoutCredentials = TotusProfileImportSummary(profiles: [profile], credentialsToEnter: 0)
        let withCredentials = TotusProfileImportSummary(profiles: [profile], credentialsToEnter: 1)
        XCTAssertEqual(TotusProfilesModel.importMessage(for: withoutCredentials), count)
        XCTAssertEqual(TotusProfilesModel.importMessage(for: withCredentials),
                       count + " " + String(format: TotusStrings.Profiles.Import.credentials, 1))
    }

    // MARK: - Helpers

    private func makeTransfer() -> TotusProfileTransfer {
        TotusProfileTransfer(manager: manager, cookies: cookies)
    }

    private func makeWorkProfile() -> TotusProfile {
        let work = TotusProfile(name: "Work",
                                color: .red,
                                proxy: TotusProxySettings(kind: .socks5,
                                                          host: "proxy.example",
                                                          port: 1080,
                                                          hasCredential: true))
        credentials.credentials[work.id] = Self.credential
        return work
    }

    private func makeCookie(name: String,
                            value: String,
                            expires: Date? = nil,
                            sameSite: HTTPCookieStringPolicy? = nil) throws -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: ".example.com",
            .path: "/",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
        ]
        if let expires { properties[.expires] = expires }
        if let sameSite { properties[.sameSitePolicy] = sameSite.rawValue }
        return try XCTUnwrap(HTTPCookie(properties: properties))
    }

    private func exportedJSON(_ file: TotusProfileExportFile) throws -> String {
        String(decoding: try TotusProfileExportDocument(file: file).data, as: UTF8.self)
    }
}

/// Cookies of each profile, kept in memory.
@MainActor
final class TotusMemoryCookieStore: TotusProfileCookieStoring {
    var byProfile: [UUID: [HTTPCookie]] = [:]

    func cookies(ofProfile profileID: UUID?) async -> [HTTPCookie] {
        byProfile[profileID ?? TotusProfile.defaultID] ?? []
    }

    func setCookies(_ cookies: [HTTPCookie], forProfile profileID: UUID?) async {
        byProfile[profileID ?? TotusProfile.defaultID, default: []] += cookies
    }
}
