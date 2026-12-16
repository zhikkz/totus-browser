// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionInstallerTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private var registry = TotusExtensionRegistry(directory: FileManager.default.temporaryDirectory)
    private var reloads: [Set<UUID>] = []
    private let profile = UUID()
    private let installedAt = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionInstaller-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        reloads = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        reloads = []
        try await super.tearDown()
    }

    func testPrepare_aServiceWorkerExtension_unpacksItWithAPageBackground() async throws {
        let package = TotusTestZip(files: [
            "manifest.json": try manifest(["background": ["service_worker": "sw.js"],
                                           "permissions": ["storage"],
                                           "host_permissions": ["https://*.example.com/*"]]),
            "sw.js": "importScripts('lib.js');\nchrome.runtime.onInstalled.addListener(() => {});\n",
            "lib.js": "self.lib = 1;\n"
        ]).build()

        let draft = try await makeInstaller().prepare(package: package, source: .chromeWebStore, storeID: "store-id")

        XCTAssertEqual(draft.name, "Installer check")
        XCTAssertEqual(draft.version, "1.2")
        XCTAssertEqual(draft.compatibility.notes, [.backgroundAsPage])
        XCTAssertTrue(draft.compatibility.canInstall)
        XCTAssertTrue(draft.permissions.contains("storage"))
        XCTAssertTrue(draft.hostPatterns.contains("https://*.example.com/*"), "\(draft.hostPatterns)")
        XCTAssertEqual(draft.folder.deletingLastPathComponent().standardizedFileURL.path,
                       registry.stagingDirectory.standardizedFileURL.path)
        let written = try Data(contentsOf: draft.folder.appendingPathComponent("manifest.json"))
        let background = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any])["background"]
        XCTAssertEqual((background as? [String: Any])?["scripts"] as? [String],
                       [TotusExtensionBackgroundRewrite.shimPath, "lib.js", "sw.js"])
        let shim = draft.folder.appendingPathComponent(TotusExtensionBackgroundRewrite.shimPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shim.path))
    }

    func testPrepare_blockingWebRequest_isNoted() async throws {
        let package = TotusTestZip(files: [
            "manifest.json": try manifest(["manifest_version": 2,
                                           "background": ["scripts": ["background.js"]],
                                           "permissions": ["webRequest", "webRequestBlocking", "<all_urls>"]]),
            "background.js": "chrome.webRequest.onBeforeRequest.addListener(() => ({}), { urls: ['<all_urls>'] });\n"
        ]).build()

        let draft = try await makeInstaller().prepare(package: package, source: .firefoxAddons, storeID: nil)

        XCTAssertEqual(draft.compatibility.notes, [.blockingWebRequest, .backgroundStopsWhenIdle])
        XCTAssertTrue(draft.compatibility.canInstall)
        XCTAssertTrue(draft.hostPatterns.contains("<all_urls>"), "\(draft.hostPatterns)")
        let written = try Data(contentsOf: draft.folder.appendingPathComponent("manifest.json"))
        let background = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any])["background"]
        XCTAssertEqual((background as? [String: Any])?["persistent"] as? Bool, false)
        XCTAssertEqual((background as? [String: Any])?["scripts"] as? [String], ["background.js"])
    }

    func testPrepare_withoutAManifest_leavesNothing() async throws {
        let package = TotusTestZip(files: ["background.js": "1;"]).build()

        do {
            _ = try await makeInstaller().prepare(package: package, source: .file, storeID: nil)
            XCTFail("A package without a manifest was prepared")
        } catch {
            XCTAssertEqual(error as? TotusExtensionInstallError, .noManifest)
        }
        XCTAssertEqual(try stagedFolders(), [])
    }

    func testPrepare_whenWebKitCannotReadIt_leavesNothing() async throws {
        let package = TotusTestZip(files: ["manifest.json": try manifest([:])]).build()
        let installer = makeInstaller(loadExtension: { _ in throw CocoaError(.fileReadCorruptFile) })

        do {
            _ = try await installer.prepare(package: package, source: .file, storeID: nil)
            XCTFail("A package WebKit could not read was prepared")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
        }
        XCTAssertEqual(try stagedFolders(), [])
    }

    func testABackgroundThatCannotRun_isNotInstalled() async throws {
        let package = TotusTestZip(files: [
            "manifest.json": try manifest(["background": ["service_worker": "sw.js"]]),
            "sw.js": "const name = 'lib.js';\nimportScripts(name);\n"
        ]).build()
        let installer = makeInstaller()
        let draft = try await installer.prepare(package: package, source: .file, storeID: nil)
        XCTAssertFalse(draft.compatibility.canInstall)

        do {
            try await installer.install(draft, inProfiles: [profile], runsInPrivateTabs: false)
            XCTFail("An extension whose background cannot run was installed")
        } catch {
            XCTAssertEqual(error as? TotusExtensionInstallError, .cannotRun)
        }
        XCTAssertEqual(try registry.load(), .empty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: registry.folder(of: draft.id).path))
        XCTAssertTrue(reloads.isEmpty)
    }

    func testInstall_movesItIntoPlace_savesIt_andBringsItsProfilesPagesBackWithIt() async throws {
        let runtime = makeRuntime()
        await runtime.start().value
        let installer = makeInstaller(runtime: runtime)
        let package = TotusTestZip(files: [
            "manifest.json": try manifest(["background": ["scripts": ["background.js"]], "permissions": ["storage"]]),
            "background.js": "1;\n"
        ]).build()
        let draft = try await installer.prepare(package: package, source: .chromeWebStore, storeID: "store-id")

        let installed = try await installer.install(draft, inProfiles: [profile], runsInPrivateTabs: true)

        XCTAssertEqual(installed.id, draft.id)
        XCTAssertEqual(installed.source, .chromeWebStore)
        XCTAssertEqual(installed.storeID, "store-id")
        XCTAssertEqual(installed.name, "Installer check")
        XCTAssertEqual(installed.version, "1.2")
        XCTAssertEqual(installed.manifestVersion, 3)
        XCTAssertTrue(installed.isEnabled)
        XCTAssertEqual(installed.profileIDs, [profile])
        XCTAssertTrue(installed.runsInPrivateTabs)
        XCTAssertEqual(installed.grantedPermissions, draft.permissions)
        XCTAssertEqual(installed.installedAt, installedAt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.folder.path))
        let manifestFile = registry.folder(of: draft.id).appendingPathComponent("manifest.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestFile.path))
        XCTAssertEqual(try registry.load().extensions, [installed])
        XCTAssertEqual(runtime.list.extensions, [installed])
        XCTAssertEqual(reloads, [[profile]])
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertEqual(controller.extensionContexts.map(\.uniqueIdentifier), [installed.contextIdentifier])
    }

    func testUpdate_replacesTheFilesAndKeepsItsIDWhereItRunsAndItsGrants() async throws {
        let runtime = makeRuntime()
        await runtime.start().value
        let installer = makeInstaller(runtime: runtime)
        var installed = try await install(version: "1.2", permissions: ["storage"], with: installer)
        installed.grantedHostPatterns = ["https://example.com/*"]
        let draft = try await installer.prepare(package: try package(version: "1.3", permissions: ["storage", "tabs"]),
                                                source: .chromeWebStore,
                                                storeID: "store-id")

        let updated = try await installer.update(installed, with: draft)

        XCTAssertEqual(updated.id, installed.id)
        XCTAssertEqual(updated.version, "1.3")
        XCTAssertEqual(updated.profileIDs, [profile])
        XCTAssertEqual(updated.installedAt, installed.installedAt)
        XCTAssertEqual(updated.grantedPermissions, Set(installed.grantedPermissions).union(draft.permissions).sorted())
        XCTAssertTrue(updated.grantedPermissions.contains("tabs"))
        XCTAssertEqual(updated.grantedHostPatterns, ["https://example.com/*"])
        XCTAssertEqual(try registry.load().extensions, [updated])
        XCTAssertEqual(runtime.list.extensions, [updated])
        XCTAssertEqual(try installedVersion(of: installed.id), "1.3")
        XCTAssertEqual(try stagedFolders(), [])
        XCTAssertEqual(reloads, [[profile], [profile]])
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertEqual(controller.extensionContexts.map(\.uniqueIdentifier), [installed.contextIdentifier])
        XCTAssertEqual(controller.extensionContexts.first?.webExtension.displayVersion, "1.3")
    }

    func testUpdate_thatCannotLoad_keepsThePreviousVersion() async throws {
        let runtime = makeRuntime()
        await runtime.start().value
        let installed = try await install(version: "1.2", permissions: ["storage"], with: makeInstaller(runtime: runtime))
        let destination = registry.folder(of: installed.id).standardizedFileURL.path
        let installer = makeInstaller(runtime: runtime) { url in
            guard url.standardizedFileURL.path != destination else { throw CocoaError(.fileReadCorruptFile) }
            return try await WKWebExtension(resourceBaseURL: url)
        }
        let draft = try await installer.prepare(package: try package(version: "1.3", permissions: ["storage"]),
                                                source: .chromeWebStore,
                                                storeID: "store-id")

        do {
            try await installer.update(installed, with: draft)
            XCTFail("An update that could not be loaded was saved")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
        }

        XCTAssertEqual(try registry.load().extensions, [installed])
        XCTAssertEqual(try installedVersion(of: installed.id), "1.2")
        XCTAssertEqual(try stagedFolders(), [])
        XCTAssertEqual(reloads, [[profile]])
    }

    func testUpdate_ofAnExtensionRemovedMeanwhile_keepsNothing() async throws {
        let runtime = makeRuntime()
        await runtime.start().value
        let installer = makeInstaller(runtime: runtime)
        let installed = try await install(version: "1.2", permissions: ["storage"], with: installer)
        let draft = try await installer.prepare(package: try package(version: "1.3", permissions: ["storage"]),
                                                source: .chromeWebStore,
                                                storeID: "store-id")
        try await runtime.remove(installed.id, storedInProfiles: [profile])

        do {
            try await installer.update(installed, with: draft)
            XCTFail("An update of a removed extension was saved")
        } catch {
            XCTAssertEqual(error as? TotusExtensionInstallError, .notInstalled)
        }

        XCTAssertEqual(try registry.load(), .empty)
    }

    func testDiscard_deletesTheUnpackedFiles() async throws {
        let package = TotusTestZip(files: ["manifest.json": try manifest([:])]).build()
        let installer = makeInstaller()
        let draft = try await installer.prepare(package: package, source: .file, storeID: nil)

        installer.discard(draft)

        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.folder.path))
    }

    func testStart_deletesWhatAnUnfinishedInstallLeft() async throws {
        let leftover = registry.stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)

        await makeRuntime().start().value

        XCTAssertFalse(FileManager.default.fileExists(atPath: registry.stagingDirectory.path))
    }

    // MARK: - Helpers

    private func makeRuntime() -> TotusExtensionRuntime {
        TotusExtensionRuntime(
            registry: registry,
            profileSetup: { _ in
                TotusExtensionProfileSetup(dataStore: .nonPersistent(), preferences: WKPreferences(), switchesLeftOn: [])
            },
            reloadProfiles: { [unowned self] profileIDs, change in
                reloads.append(profileIDs)
                change()
            },
            delegate: nil,
            actionsDidChange: {}
        )
    }

    private func makeInstaller(
        runtime: TotusExtensionRuntime? = nil,
        loadExtension: @escaping TotusExtensionRuntime.LoadExtension = { try await WKWebExtension(resourceBaseURL: $0) }
    ) -> TotusExtensionInstaller {
        TotusExtensionInstaller(registry: registry,
                                runtime: runtime ?? makeRuntime(),
                                loadExtension: loadExtension,
                                now: { [installedAt] in installedAt })
    }

    private func manifest(_ values: [String: Any]) throws -> String {
        var manifest: [String: Any] = ["manifest_version": 3, "name": "Installer check", "version": "1.2"]
        manifest.merge(values) { $1 }
        return String(decoding: try JSONSerialization.data(withJSONObject: manifest), as: UTF8.self)
    }

    @discardableResult
    private func install(version: String,
                         permissions: [String],
                         with installer: TotusExtensionInstaller) async throws -> TotusInstalledExtension {
        let draft = try await installer.prepare(package: try package(version: version, permissions: permissions),
                                                source: .chromeWebStore,
                                                storeID: "store-id")
        return try await installer.install(draft, inProfiles: [profile], runsInPrivateTabs: false)
    }

    private func package(version: String, permissions: [String]) throws -> Data {
        TotusTestZip(files: [
            "manifest.json": try manifest(["version": version,
                                           "background": ["scripts": ["background.js"]],
                                           "permissions": permissions]),
            "background.js": "1;\n"
        ]).build()
    }

    private func installedVersion(of id: UUID) throws -> String? {
        let data = try Data(contentsOf: registry.folder(of: id).appendingPathComponent("manifest.json"))
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? String
    }

    private func stagedFolders() throws -> [String] {
        let path = registry.stagingDirectory.path
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: path)
    }
}
