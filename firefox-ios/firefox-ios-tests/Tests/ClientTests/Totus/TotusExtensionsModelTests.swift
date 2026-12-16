// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionsModelTests: XCTestCase {
    private typealias Strings = TotusStrings.Extensions

    private var directory = FileManager.default.temporaryDirectory
    private var registry = TotusExtensionRegistry(directory: FileManager.default.temporaryDirectory)
    private var reloads: [Set<UUID>] = []
    private let work = UUID()
    private let home = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionsModel-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        reloads = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        reloads = []
        try await super.tearDown()
    }

    func testExtensions_areSortedByName() async throws {
        try save([installed(named: "Zeta"), installed(named: "alpha"), installed(named: "Beta")])

        let model = await makeModel()

        XCTAssertEqual(model.extensions.map(\.name), ["alpha", "Beta", "Zeta"])
    }

    func testSummary_isOffNowhereOrTheProfileNames() async throws {
        var off = installed(named: "Off", in: [work])
        off.isEnabled = false
        let nowhere = installed(named: "Nowhere", in: [])
        let both = installed(named: "Both", in: [home, work])
        try save([off, nowhere, both])

        let model = await makeModel()

        XCTAssertEqual(model.summary(of: off), Strings.settingsOff)
        XCTAssertEqual(model.summary(of: nowhere), Strings.settingsNoProfiles)
        XCTAssertEqual(model.summary(of: both), "Work, Home")
    }

    func testSites_areListedAsTheInstallSheetListsThem() async throws {
        var granted = installed(named: "Sites")
        granted.grantedHostPatterns = ["*://b.example/*", "<all_urls>", "*://a.example/*"]
        try save([granted])

        let model = await makeModel()

        XCTAssertEqual(model.sites(of: granted), TotusExtensionInstallModel.Details.sites(of: granted.grantedHostPatterns))
    }

    func testSetEnabled_savesItAndReloadsItsProfiles() async throws {
        let running = installed(named: "Running", in: [work])
        try save([running])
        let model = await makeModel()

        await model.setEnabled(false, for: running.id)

        XCTAssertEqual(model.installed(withID: running.id)?.isEnabled, false)
        XCTAssertEqual(try registry.load().extensions.first?.isEnabled, false)
        XCTAssertEqual(reloads, [[work]])
        XCTAssertFalse(model.isSaving)
        XCTAssertNil(model.failure)
    }

    func testSetRuns_addsAndTakesOutAProfile() async throws {
        let running = installed(named: "Running", in: [work])
        try save([running])
        let model = await makeModel()

        await model.setRuns(true, inProfile: home, for: running.id)
        XCTAssertEqual(model.installed(withID: running.id)?.profileIDs, [work, home])

        await model.setRuns(false, inProfile: work, for: running.id)
        XCTAssertEqual(model.installed(withID: running.id)?.profileIDs, [home])
        XCTAssertEqual(try registry.load().extensions.first?.profileIDs, [home])
        XCTAssertEqual(reloads, [[work, home], [work, home]])
    }

    func testSetRunsInPrivateTabs_savesIt() async throws {
        let running = installed(named: "Running", in: [work])
        try save([running])
        let model = await makeModel()

        await model.setRunsInPrivateTabs(true, for: running.id)

        XCTAssertEqual(model.installed(withID: running.id)?.runsInPrivateTabs, true)
        XCTAssertEqual(try registry.load().extensions.first?.runsInPrivateTabs, true)
    }

    func testChange_thatCannotBeSaved_saysSoAndKeepsTheList() async throws {
        let running = installed(named: "Running", in: [work])
        try save([running])
        let model = await makeModel()
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: directory)

        await model.setEnabled(false, for: running.id)

        XCTAssertEqual(model.failure, Strings.settingsSaveFailed)
        XCTAssertEqual(model.installed(withID: running.id)?.isEnabled, true)
        XCTAssertEqual(reloads, [])
    }

    func testRemove_takesItOutWithItsFiles() async throws {
        let removing = installed(named: "Removing", in: [work])
        let staying = installed(named: "Staying", in: [home])
        try save([removing, staying])
        let model = await makeModel()

        await model.remove(removing.id)

        XCTAssertEqual(model.extensions.map(\.id), [staying.id])
        XCTAssertEqual(try registry.load().extensions.map(\.id), [staying.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: registry.folder(of: removing.id).path))
        XCTAssertNil(model.failure)
    }

    func testImportFile_showsTheInstallSheetForThePackage() async throws {
        let model = await makeModel()
        let file = directory.appendingPathComponent("picked.zip")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try package().write(to: file)

        await model.importFile(at: file)

        let install = try XCTUnwrap(model.install)
        XCTAssertEqual(install.phase, .ready)
        XCTAssertEqual(install.details?.name, "Picked")
        XCTAssertEqual(install.selectedProfiles, [home])
        await install.add()
        model.installClosed()
        XCTAssertNil(model.install)
        XCTAssertEqual(model.extensions.map(\.name), ["Picked"])
        XCTAssertEqual(model.extensions.first?.source, .file)
    }

    func testImportFile_thatCannotBeRead_saysSo() async throws {
        let model = await makeModel()

        await model.importFile(at: directory.appendingPathComponent("missing.zip"))

        XCTAssertEqual(model.install?.phase, .failed(Strings.unreadable))
    }

    func testRead_refusesAFileLargerThanTheLimit() throws {
        let file = directory.appendingPathComponent("large.zip")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(count: 8).write(to: file)

        XCTAssertEqual(try TotusExtensionsModel.read(file, maxSize: 8), Data(count: 8))
        XCTAssertThrowsError(try TotusExtensionsModel.read(file, maxSize: 7)) { error in
            XCTAssertEqual(error as? TotusExtensionDownload.Error, .tooLarge)
        }
    }

    // MARK: - Helpers

    private func makeModel() async -> TotusExtensionsModel {
        let runtime = TotusExtensionRuntime(
            registry: registry,
            loadExtension: { _ in throw TotusExtensionInstallError.noManifest },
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
        await runtime.start().value
        return TotusExtensionsModel(
            runtime: runtime,
            profiles: [.init(id: work, name: "Work"), .init(id: home, name: "Home")],
            currentProfile: home,
            makeInstaller: { [registry] in TotusExtensionInstaller(registry: registry, runtime: runtime) }
        )
    }

    private func installed(named name: String, in profiles: Set<UUID> = []) -> TotusInstalledExtension {
        TotusInstalledExtension(id: UUID(),
                                source: .file,
                                storeID: nil,
                                name: name,
                                version: "1.0",
                                manifestVersion: 3,
                                isEnabled: true,
                                profileIDs: profiles,
                                runsInPrivateTabs: false,
                                grantedPermissions: [],
                                grantedHostPatterns: [],
                                installedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func save(_ extensions: [TotusInstalledExtension]) throws {
        try registry.save(TotusExtensionList(version: 1, extensions: extensions))
        for installed in extensions {
            try FileManager.default.createDirectory(at: registry.folder(of: installed.id), withIntermediateDirectories: true)
        }
    }

    private func package() throws -> Data {
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Picked",
            "version": "1.0",
            "permissions": ["storage"],
            "background": ["scripts": ["background.js"]]
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: manifest), as: UTF8.self)
        return TotusTestZip(files: ["manifest.json": json, "background.js": "1;\n"]).build()
    }
}
