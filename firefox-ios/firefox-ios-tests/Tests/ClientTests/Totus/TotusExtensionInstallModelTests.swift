// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
import Foundation
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionInstallModelTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private var registry = TotusExtensionRegistry(directory: FileManager.default.temporaryDirectory)
    private let profile = UUID()
    private let otherProfile = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionInstallModel-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    // MARK: - Download

    func testDownload_fromTheChromeWebStore_isThePackageItself() async throws {
        let link = TotusExtensionStoreLink.chromeWebStore(id: String(repeating: "a", count: 32))
        let requestURL = try XCTUnwrap(link.requestURL)
        let fetcher = FakeFetcher(responses: [requestURL: (200, Data("crx".utf8))])

        let package = try await TotusExtensionDownload.package(for: link, fetch: fetcher.fetch)

        XCTAssertEqual(package, Data("crx".utf8))
        XCTAssertEqual(fetcher.requested, [requestURL])
    }

    func testDownload_anErrorStatus_fails() async throws {
        let link = TotusExtensionStoreLink.chromeWebStore(id: String(repeating: "a", count: 32))
        let fetcher = FakeFetcher(responses: [try XCTUnwrap(link.requestURL): (404, Data())])

        await assertDownload(link, fetcher: fetcher, throws: TotusExtensionDownload.Error.failed)
    }

    func testDownload_anAnswerWithoutAPackage_saysNothingWasOffered() async throws {
        let link = TotusExtensionStoreLink.chromeWebStore(id: String(repeating: "a", count: 32))
        let fetcher = FakeFetcher(responses: [try XCTUnwrap(link.requestURL): (204, Data())])

        await assertDownload(link, fetcher: fetcher, throws: TotusExtensionDownload.Error.nothingOffered)
    }

    func testDownload_largerThanTheLimit_fails() async throws {
        let link = TotusExtensionStoreLink.chromeWebStore(id: String(repeating: "a", count: 32))
        let fetcher = FakeFetcher(responses: [try XCTUnwrap(link.requestURL): (200, Data(count: 11))])

        do {
            _ = try await TotusExtensionDownload.package(for: link, maxSize: 10, fetch: fetcher.fetch)
            XCTFail("A package over the limit was downloaded")
        } catch {
            XCTAssertEqual(error as? TotusExtensionDownload.Error, .tooLarge)
        }
    }

    func testDownload_fromFirefoxAddons_readsTheDetailsAndChecksTheFile() async throws {
        let link = TotusExtensionStoreLink.firefoxAddons(slug: "an-addon")
        let fileURL = try XCTUnwrap(URL(string: "https://addons.mozilla.org/firefox/downloads/file/1/an_addon.xpi"))
        let package = Data("xpi".utf8)
        let fetcher = FakeFetcher(responses: [
            try XCTUnwrap(link.requestURL): (200, details(fileURL: fileURL, sha256: sha256(package))),
            fileURL: (200, package)
        ])

        let downloaded = try await TotusExtensionDownload.package(for: link, fetch: fetcher.fetch)

        XCTAssertEqual(downloaded, package)
        XCTAssertEqual(fetcher.requested, [try XCTUnwrap(link.requestURL), fileURL])
    }

    func testDownload_aFileThatDoesNotMatchItsChecksum_fails() async throws {
        let link = TotusExtensionStoreLink.firefoxAddons(slug: "an-addon")
        let fileURL = try XCTUnwrap(URL(string: "https://addons.mozilla.org/firefox/downloads/file/1/an_addon.xpi"))
        let fetcher = FakeFetcher(responses: [
            try XCTUnwrap(link.requestURL): (200, details(fileURL: fileURL, sha256: sha256(Data("other".utf8)))),
            fileURL: (200, Data("xpi".utf8))
        ])

        await assertDownload(link, fetcher: fetcher, throws: TotusExtensionDownload.Error.checksumMismatch)
    }

    func testDownload_aFileElsewhere_isNotFetched() async throws {
        let link = TotusExtensionStoreLink.firefoxAddons(slug: "an-addon")
        let elsewhere = try XCTUnwrap(URL(string: "https://example.com/an_addon.xpi"))
        let fetcher = FakeFetcher(responses: [
            try XCTUnwrap(link.requestURL): (200, details(fileURL: elsewhere, sha256: nil))
        ])

        await assertDownload(link, fetcher: fetcher, throws: TotusFirefoxAddonFile.Error.notFromFirefoxAddons)
        XCTAssertEqual(fetcher.requested, [try XCTUnwrap(link.requestURL)])
    }

    // MARK: - Install sheet

    func testLoad_listsWhatItAsksFor_andAddsItToThePickedProfiles() async throws {
        let model = makeModel()
        XCTAssertEqual(model.selectedProfiles, [profile])

        await model.load(source: .chromeWebStore, storeID: "store-id") { try self.package() }

        XCTAssertEqual(model.phase, .ready)
        let details = try XCTUnwrap(model.details)
        XCTAssertEqual(details.name, "Sheet check")
        XCTAssertEqual(details.version, "2.0")
        XCTAssertTrue(details.permissions.contains("storage"))
        XCTAssertEqual(details.sites, [TotusStrings.Extensions.allSites])
        XCTAssertEqual(details.notes, [])
        XCTAssertTrue(model.canAdd)

        model.selectedProfiles = [profile, otherProfile]
        model.runsInPrivateTabs = true
        await model.add()

        XCTAssertEqual(model.phase, .installed)
        let installed = try XCTUnwrap(try registry.load().extensions.first)
        XCTAssertEqual(installed.profileIDs, [profile, otherProfile])
        XCTAssertTrue(installed.runsInPrivateTabs)
        XCTAssertEqual(installed.storeID, "store-id")
    }

    func testAdd_withoutAProfile_isNotPossible() async throws {
        let model = makeModel()
        await model.load(source: .file, storeID: nil) { try self.package() }

        model.selectedProfiles = []
        await model.add()

        XCTAssertFalse(model.canAdd)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(try registry.load(), .empty)
    }

    func testLoad_whenTheDownloadFails_saysSo() async {
        let model = makeModel()

        await model.load(source: .chromeWebStore, storeID: nil) { throw TotusExtensionDownload.Error.failed }

        XCTAssertEqual(model.phase, .failed(TotusStrings.Extensions.downloadFailed))
        XCTAssertNil(model.details)
    }

    func testLoad_somethingThatIsNotAnExtension_saysSo() async {
        let model = makeModel()

        await model.load(source: .file, storeID: nil) { Data("not a package".utf8) }

        XCTAssertEqual(model.phase, .failed(TotusStrings.Extensions.unreadable))
    }

    func testClose_beforeThePackageArrives_leavesNothing() async throws {
        let model = makeModel()

        await model.load(source: .file, storeID: nil) {
            model.close()
            return try self.package()
        }

        let staged = (try? FileManager.default.contentsOfDirectory(atPath: registry.stagingDirectory.path)) ?? []
        XCTAssertEqual(staged, [])
        XCTAssertNil(model.details)
    }

    func testClose_afterChecking_deletesTheUnpackedFiles() async throws {
        let model = makeModel()
        await model.load(source: .file, storeID: nil) { try self.package() }

        model.close()

        let staged = (try? FileManager.default.contentsOfDirectory(atPath: registry.stagingDirectory.path)) ?? []
        XCTAssertEqual(staged, [])
    }

    func testMessages_forEachFailure() {
        typealias Strings = TotusStrings.Extensions
        XCTAssertEqual(TotusExtensionInstallModel.message(for: TotusExtensionDownload.Error.checksumMismatch),
                       Strings.checksumMismatch)
        XCTAssertEqual(TotusExtensionInstallModel.message(for: TotusExtensionDownload.Error.tooLarge), Strings.tooLarge)
        XCTAssertEqual(TotusExtensionInstallModel.message(for: TotusExtensionDownload.Error.nothingOffered),
                       Strings.nothingOffered)
        XCTAssertEqual(TotusExtensionInstallModel.message(for: TotusZipArchive.Error.tooLarge), Strings.tooLarge)
        XCTAssertEqual(TotusExtensionInstallModel.message(for: URLError(.notConnectedToInternet)), Strings.downloadFailed)
        XCTAssertEqual(TotusExtensionInstallModel.message(for: TotusExtensionInstallError.noManifest), Strings.unreadable)
    }

    // MARK: - Helpers

    private func makeModel() -> TotusExtensionInstallModel {
        let runtime = TotusExtensionRuntime(
            registry: registry,
            profileSetup: { _ in
                TotusExtensionProfileSetup(dataStore: .nonPersistent(), preferences: WKPreferences(), switchesLeftOn: [])
            },
            reloadProfiles: { _, change in change() },
            delegate: nil,
            actionsDidChange: {}
        )
        return TotusExtensionInstallModel(
            installer: TotusExtensionInstaller(registry: registry, runtime: runtime),
            profiles: [.init(id: profile, name: "Work"), .init(id: otherProfile, name: "Home")],
            selectedProfile: profile
        )
    }

    private func package() throws -> Data {
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Sheet check",
            "version": "2.0",
            "permissions": ["storage"],
            "host_permissions": ["<all_urls>", "*://*/*"],
            "background": ["scripts": ["background.js"]]
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: manifest), as: UTF8.self)
        return TotusTestZip(files: ["manifest.json": json, "background.js": "1;\n"]).build()
    }

    private func details(fileURL: URL, sha256: String?) -> Data {
        var file: [String: Any] = ["url": fileURL.absoluteString]
        file["hash"] = sha256.map { "sha256:" + $0 }
        let object: [String: Any] = ["current_version": ["file": file]]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func assertDownload<Failure: Error & Equatable>(_ link: TotusExtensionStoreLink,
                                                            fetcher: FakeFetcher,
                                                            throws expected: Failure,
                                                            file: StaticString = #filePath,
                                                            line: UInt = #line) async {
        do {
            _ = try await TotusExtensionDownload.package(for: link, fetch: fetcher.fetch)
            XCTFail("The download did not fail", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? Failure, expected, file: file, line: line)
        }
    }
}

/// Answers requests from a table, by URL, and records them.
@MainActor
private final class FakeFetcher {
    private let responses: [URL: (Int, Data)]
    private(set) var requested: [URL] = []

    init(responses: [URL: (Int, Data)]) {
        self.responses = responses
    }

    func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        requested.append(url)
        guard let (status, data) = responses[url],
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.cannotFindHost) }
        return (data, response)
    }
}
