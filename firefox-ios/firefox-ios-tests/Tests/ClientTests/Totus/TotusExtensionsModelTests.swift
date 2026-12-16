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
    private var served = Data()
    private var fetched: [URL] = []
    private var openedPages: [URL] = []
    private var openedInProfiles: [UUID] = []
    private let work = UUID()
    private let home = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionsModel-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        reloads = []
        served = Data()
        fetched = []
        openedPages = []
        openedInProfiles = []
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

    func testRevokePermission_takesItBack() async throws {
        var granted = installed(named: "Granted", in: [work])
        granted.grantedPermissions = ["storage", "tabs"]
        try save([granted])
        let model = await makeModel()

        await model.revokePermission("tabs", for: granted.id)

        XCTAssertEqual(model.installed(withID: granted.id)?.grantedPermissions, ["storage"])
        XCTAssertEqual(try registry.load().extensions.first?.grantedPermissions, ["storage"])
        XCTAssertEqual(reloads, [[work]])
    }

    func testRevokeSite_ofAllSites_takesBackEveryPatternShownAsIt() async throws {
        var granted = installed(named: "Granted", in: [work])
        granted.grantedHostPatterns = ["<all_urls>", "*://*/*", "https://example.com/*"]
        try save([granted])
        let model = await makeModel()
        XCTAssertEqual(model.sites(of: granted), [Strings.allSites, "https://example.com/*"].sorted())

        await model.revokeSite(Strings.allSites, for: granted.id)

        XCTAssertEqual(model.installed(withID: granted.id)?.grantedHostPatterns, ["https://example.com/*"])
    }

    func testOptionsPage_opensInTheCurrentProfileWhenItRunsThere() async throws {
        let withOptions = installed(named: "Options", in: [work, home])
        try save([withOptions], options: true)
        let model = await makeModel(loadExtension: { try await WKWebExtension(resourceBaseURL: $0) })

        model.openOptionsPage(of: withOptions.id)

        XCTAssertEqual(model.optionsProfile(of: withOptions.id), home)
        XCTAssertEqual(openedInProfiles, [home])
        XCTAssertEqual(openedPages.first?.scheme, "webkit-extension")
        XCTAssertEqual(openedPages.first?.host, withOptions.contextIdentifier)
        XCTAssertEqual(openedPages.first?.path, "/options.html")
    }

    func testOptionsPage_otherwiseOpensInTheFirstProfileItRunsIn() async throws {
        let withOptions = installed(named: "Options", in: [work])
        try save([withOptions], options: true)
        let model = await makeModel(loadExtension: { try await WKWebExtension(resourceBaseURL: $0) })

        XCTAssertEqual(model.optionsProfile(of: withOptions.id), work)
    }

    func testOptionsPage_ofAnExtensionWithoutOne_isNotOffered() async throws {
        let withoutOptions = installed(named: "No options", in: [home])
        try save([withoutOptions], options: false)
        let model = await makeModel(loadExtension: { try await WKWebExtension(resourceBaseURL: $0) })

        model.openOptionsPage(of: withoutOptions.id)

        XCTAssertNil(model.optionsProfile(of: withoutOptions.id))
        XCTAssertEqual(openedPages, [])
    }

    func testCanCheckForUpdate_onlyForAnExtensionFromAStore() async throws {
        let fromFile = installed(named: "File")
        let fromStore = installed(named: "Store", source: .chromeWebStore, storeID: Self.chromeID)
        try save([fromFile, fromStore])
        let model = await makeModel()

        XCTAssertFalse(model.canCheckForUpdate(fromFile.id))
        XCTAssertTrue(model.canCheckForUpdate(fromStore.id))
    }

    func testCheckForUpdate_ofTheVersionInstalled_saysItIsUpToDate() async throws {
        let fromStore = installed(named: "Picked", in: [work], source: .chromeWebStore, storeID: Self.chromeID)
        try save([fromStore])
        served = try package(version: "1.0")
        let model = await makeModel()

        await model.checkForUpdate(of: fromStore.id)

        XCTAssertEqual(model.update?.phase, .upToDate)
        XCTAssertEqual(fetched.map(\.host), ["clients2.google.com"])
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: registry.stagingDirectory.path)) ?? []
        XCTAssertEqual(staged, [])
    }

    func testCheckForUpdate_ofANewerVersion_updatesItOnceConfirmed() async throws {
        let fromStore = installed(named: "Picked", in: [work], source: .chromeWebStore, storeID: Self.chromeID)
        try save([fromStore])
        served = try package(version: "2.0")
        let model = await makeModel()

        await model.checkForUpdate(of: fromStore.id)
        let update = try XCTUnwrap(model.update)
        XCTAssertEqual(update.phase, .ready)
        XCTAssertEqual(update.details?.version, "2.0")
        XCTAssertTrue(update.canAdd)
        await update.add()
        model.updateClosed()

        XCTAssertEqual(update.phase, .installed)
        XCTAssertNil(model.update)
        XCTAssertEqual(model.extensions.map(\.id), [fromStore.id])
        XCTAssertEqual(model.extensions.first?.version, "2.0")
        XCTAssertEqual(model.extensions.first?.profileIDs, [work])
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

    private static let chromeID = String(repeating: "b", count: 32)

    private func makeModel(
        loadExtension: @escaping TotusExtensionRuntime.LoadExtension = { _ in throw TotusExtensionInstallError.noManifest }
    ) async -> TotusExtensionsModel {
        let runtime = TotusExtensionRuntime(
            registry: registry,
            loadExtension: loadExtension,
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
            fetch: { [unowned self] request in
                let url = request.url ?? URL(fileURLWithPath: "/")
                fetched.append(url)
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
                return (served, response ?? URLResponse())
            },
            openPage: { [unowned self] url, profileID in
                openedPages.append(url)
                openedInProfiles.append(profileID)
            },
            makeInstaller: { [registry] in TotusExtensionInstaller(registry: registry, runtime: runtime) }
        )
    }

    private func installed(named name: String,
                           in profiles: Set<UUID> = [],
                           source: TotusInstalledExtension.Source = .file,
                           storeID: String? = nil) -> TotusInstalledExtension {
        TotusInstalledExtension(id: UUID(),
                                source: source,
                                storeID: storeID,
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

    /// Saves the list and gives each extension a folder; with `options`, the extension's files, and an options page
    /// when it is true.
    private func save(_ extensions: [TotusInstalledExtension], options: Bool? = nil) throws {
        try registry.save(TotusExtensionList(version: 1, extensions: extensions))
        for installed in extensions {
            let folder = registry.folder(of: installed.id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let options else { continue }
            for (path, contents) in try files(name: installed.name, version: installed.version, options: options) {
                try Data(contents.utf8).write(to: folder.appendingPathComponent(path))
            }
        }
    }

    private func package(version: String = "1.0") throws -> Data {
        TotusTestZip(files: try files(name: "Picked", version: version, options: false)).build()
    }

    private func files(name: String, version: String, options: Bool) throws -> [String: String] {
        var manifest: [String: Any] = [
            "manifest_version": 3,
            "name": name,
            "version": version,
            "permissions": ["storage"],
            "background": ["scripts": ["background.js"]]
        ]
        var files = ["background.js": "1;\n"]
        if options {
            manifest["options_ui"] = ["page": "options.html"]
            files["options.html"] = "<!DOCTYPE html><title>Options</title>\n"
        }
        files["manifest.json"] = String(decoding: try JSONSerialization.data(withJSONObject: manifest), as: UTF8.self)
        return files
    }
}
