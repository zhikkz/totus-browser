// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionRuntimeTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private var registry = TotusExtensionRegistry(directory: FileManager.default.temporaryDirectory)
    private var setups: [UUID: TotusExtensionProfileSetup] = [:]
    private var actionChanges = 0
    private var reloads: [Set<UUID>] = []
    private let profile = UUID()
    private let otherProfile = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionRuntime-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        setups = [:]
        actionChanges = 0
        reloads = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        setups = [:]
        try await super.tearDown()
    }

    // MARK: - Registry

    func testRegistry_withoutAFile_isEmpty() throws {
        XCTAssertEqual(try registry.load(), .empty)
    }

    func testRegistry_keepsWhatItSaves() throws {
        let list = TotusExtensionList(version: 1, extensions: [installed(in: [profile])])
        try registry.save(list)
        XCTAssertEqual(try registry.load(), list)
        XCTAssertEqual(registry.folder(of: list.extensions[0].id).deletingLastPathComponent(), directory)
    }

    func testRegistry_refusesAListFromANewerVersion() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"version": 2, "extensions": [], "later": true}"#.utf8).write(to: registry.fileURL)
        XCTAssertThrowsError(try registry.load()) { error in
            XCTAssertEqual(error as? TotusExtensionRegistryError, .newerVersion(2))
        }
    }

    func testList_removeProfile_takesItOutOfEveryExtension() {
        let extensions = [installed(in: [profile, otherProfile]), installed(in: [profile])]
        var list = TotusExtensionList(version: 1, extensions: extensions)
        list.removeProfile(profile)
        XCTAssertEqual(list.extensions.map(\.profileIDs), [[otherProfile], []])
    }

    // MARK: - Controllers

    func testController_beforeStart_isNil() throws {
        try save([installed(in: [profile])])
        XCTAssertNil(makeRuntime().controller(forProfile: profile))
    }

    func testController_ofAProfileWithoutAnEnabledExtension_isNil() async throws {
        var disabled = installed(in: [otherProfile])
        disabled.isEnabled = false
        try save([installed(in: [profile]), disabled])
        let runtime = makeRuntime()
        await runtime.start().value

        XCTAssertNotNil(runtime.controller(forProfile: profile))
        XCTAssertNil(runtime.controller(forProfile: otherProfile))
        XCTAssertNil(runtime.controller(forProfile: TotusProfile.defaultID))
    }

    func testController_usesTheProfilesWebsiteDataAndSwitches() async throws {
        try save([installed(in: [profile])])
        let preferences = TotusWebPreferences().extensionPagePreferences(policy: Self.proxied)
        let store = WKWebsiteDataStore.nonPersistent()
        setups[profile] = TotusExtensionProfileSetup(dataStore: store, preferences: preferences, switchesLeftOn: [])
        let runtime = makeRuntime()
        await runtime.start().value

        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertEqual(controller.configuration.identifier, profile)
        XCTAssertTrue(controller.configuration.defaultWebsiteDataStore === store)
        let pagePreferences = controller.configuration.webViewConfiguration.preferences
        XCTAssertEqual(TotusWebKitSwitch.webRTC.isEnabled(in: pagePreferences), false)
        XCTAssertEqual(TotusWebKitSwitch.webTransport.isEnabled(in: pagePreferences), false)
        XCTAssertTrue(runtime.controller(forProfile: profile) === controller)
    }

    func testController_whenASwitchIsLeftOn_isNil() async throws {
        try save([installed(in: [profile])])
        setups[profile] = TotusExtensionProfileSetup(dataStore: .nonPersistent(),
                                                     preferences: WKPreferences(),
                                                     switchesLeftOn: [.webRTC])
        let runtime = makeRuntime()
        await runtime.start().value
        XCTAssertNil(runtime.controller(forProfile: profile))
    }

    func testController_loadsTheExtensionWithItsGrants() async throws {
        var extensionToLoad = installed(in: [profile])
        extensionToLoad.grantedHostPatterns = ["*://example.com/*"]
        try save([extensionToLoad])
        let runtime = makeRuntime()
        await runtime.start().value

        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertEqual(runtime.loadErrors, [:])
        let context = try XCTUnwrap(controller.extensionContexts.first)
        XCTAssertEqual(controller.extensionContexts.count, 1)
        XCTAssertEqual(context.uniqueIdentifier, extensionToLoad.contextIdentifier)
        XCTAssertEqual(context.baseURL.host, extensionToLoad.contextIdentifier)
        XCTAssertFalse(context.hasAccessToPrivateData)
        XCTAssertEqual(context.permissionStatus(for: .storage), .grantedExplicitly)
        let pattern = try WKWebExtension.MatchPattern(string: "*://example.com/*")
        XCTAssertEqual(context.permissionStatus(for: pattern), .grantedExplicitly)
    }

    func testController_madeBeforeTheExtensionsLoad_getsThemOnceTheyDo() async throws {
        try save([installed(in: [profile])])
        let runtime = makeRuntime()
        let loading = runtime.start()
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertTrue(controller.extensionContexts.isEmpty)

        await loading.value

        XCTAssertEqual(controller.extensionContexts.count, 1)
    }

    func testRunningController_isOnlyTheOneTabsMade() async throws {
        try save([installed(in: [profile])])
        let runtime = makeRuntime()
        await runtime.start().value
        XCTAssertNil(runtime.runningController(ofProfile: profile))

        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))

        XCTAssertTrue(runtime.runningController(ofProfile: profile) === controller)
        XCTAssertNil(runtime.runningController(ofProfile: otherProfile))
    }

    func testStart_tellsThePageButtonsOnceTheExtensionsLoad() async throws {
        try save([installed(in: [profile])])
        let runtime = makeRuntime()

        await runtime.start().value

        XCTAssertEqual(actionChanges, 1)
    }

    func testRecordGrants_keepsThemAndGrantsThemInTheOtherProfiles() async throws {
        let granting = installed(in: [profile, otherProfile])
        try save([granting])
        let runtime = makeRuntime()
        await runtime.start().value
        let asking = try XCTUnwrap(runtime.controller(forProfile: profile)?.extensionContexts.first)
        let other = try XCTUnwrap(runtime.controller(forProfile: otherProfile)?.extensionContexts.first)
        let pattern = try WKWebExtension.MatchPattern(string: "*://example.com/*")
        XCTAssertNotEqual(other.permissionStatus(for: pattern), .grantedExplicitly)

        runtime.recordGrants(permissions: ["storage"], hostPatterns: ["*://example.com/*"], to: asking)

        XCTAssertEqual(runtime.installed(withContext: asking)?.id, granting.id)
        XCTAssertEqual(runtime.list.extensions.first?.grantedHostPatterns, ["*://example.com/*"])
        XCTAssertEqual(runtime.list.extensions.first?.grantedPermissions, ["nativeMessaging", "storage"])
        XCTAssertEqual(try registry.load().extensions.first?.grantedHostPatterns, ["*://example.com/*"])
        XCTAssertEqual(other.permissionStatus(for: pattern), .grantedExplicitly)
    }

    // MARK: - Changes

    func testUpdate_savesItAndReloadsTheProfilesItRanAndRunsIn() async throws {
        let moving = installed(in: [profile])
        try save([moving])
        let runtime = makeRuntime()
        await runtime.start().value
        var changed = moving
        changed.profileIDs = [otherProfile]

        try await runtime.update(changed)

        XCTAssertEqual(reloads, [[profile, otherProfile]])
        XCTAssertEqual(runtime.list.extensions, [changed])
        XCTAssertEqual(try registry.load().extensions, [changed])
        XCTAssertEqual(actionChanges, 2)
        XCTAssertNil(runtime.controller(forProfile: profile))
        XCTAssertEqual(runtime.controller(forProfile: otherProfile)?.extensionContexts.count, 1)
    }

    func testUpdate_turningItOff_reloadsOnlyWhereItRan() async throws {
        let running = installed(in: [profile])
        try save([running])
        let runtime = makeRuntime()
        await runtime.start().value
        var changed = running
        changed.isEnabled = false

        try await runtime.update(changed)

        XCTAssertEqual(reloads, [[profile]])
        XCTAssertNil(runtime.controller(forProfile: profile))
    }

    func testUpdate_turningOnAnExtensionThatWasOff_loadsIt() async throws {
        var off = installed(in: [profile])
        off.isEnabled = false
        try save([off])
        let runtime = makeRuntime()
        await runtime.start().value
        var changed = off
        changed.isEnabled = true

        try await runtime.update(changed)

        XCTAssertEqual(reloads, [[profile]])
        XCTAssertEqual(runtime.loadErrors, [:])
        XCTAssertEqual(runtime.controller(forProfile: profile)?.extensionContexts.count, 1)
    }

    func testUpdate_revokingASite_isNotGrantedInTheNextController() async throws {
        var granting = installed(in: [profile])
        granting.grantedHostPatterns = ["*://example.com/*"]
        try save([granting])
        let runtime = makeRuntime()
        await runtime.start().value
        let pattern = try WKWebExtension.MatchPattern(string: "*://example.com/*")
        let first = try XCTUnwrap(runtime.controller(forProfile: profile)?.extensionContexts.first)
        XCTAssertEqual(first.permissionStatus(for: pattern), .grantedExplicitly)
        var changed = granting
        changed.grantedHostPatterns = []
        changed.grantedPermissions = ["nativeMessaging"]

        try await runtime.update(changed)
        await runtime.totusTearDownWebViews(ofProfile: profile)

        let next = try XCTUnwrap(runtime.controller(forProfile: profile)?.extensionContexts.first)
        XCTAssertNotEqual(next.permissionStatus(for: pattern), .grantedExplicitly)
        XCTAssertNotEqual(next.permissionStatus(for: .storage), .grantedExplicitly)
        XCTAssertEqual(next.permissionStatus(for: .nativeMessaging), .grantedExplicitly)
    }

    func testOptionsPageURL_isOnTheExtensionsAddress() async throws {
        let withOptions = installed(in: [profile], options: true)
        let without = installed(in: [profile])
        try save([withOptions, without])
        let runtime = makeRuntime()
        await runtime.start().value

        let url = try XCTUnwrap(runtime.optionsPageURL(of: withOptions.id))

        XCTAssertEqual(url.absoluteString, "webkit-extension://\(withOptions.contextIdentifier)/options.html")
        XCTAssertNil(runtime.optionsPageURL(of: without.id))
    }

    func testUpdate_ofAnExtensionNotInstalled_changesNothing() async throws {
        let runtime = makeRuntime()
        await runtime.start().value

        try await runtime.update(installed(in: [profile]))

        XCTAssertEqual(reloads, [])
        XCTAssertEqual(runtime.list, .empty)
    }

    func testRemove_deletesItsEntryFilesAndWhatItStored() async throws {
        let storing = installed(in: [profile], background: Self.storingBackground)
        let staying = installed(in: [profile])
        try save([storing, staying])
        let runtime = makeRuntime()
        await runtime.start().value
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        let storingContext = try XCTUnwrap(controller.extensionContexts.first {
            $0.uniqueIdentifier == storing.contextIdentifier
        })
        let firstRead = await readBack(in: controller, context: storingContext)
        XCTAssertEqual(firstRead, "(empty)")
        let storedBefore = await storedSize(of: storing, in: profile)
        XCTAssertGreaterThan(storedBefore, 0)
        await runtime.totusTearDownWebViews(ofProfile: profile)

        try await runtime.remove(storing.id, storedInProfiles: [profile, otherProfile])

        XCTAssertEqual(reloads, [[profile]])
        XCTAssertEqual(runtime.list.extensions, [staying])
        XCTAssertEqual(try registry.load().extensions, [staying])
        XCTAssertFalse(FileManager.default.fileExists(atPath: registry.folder(of: storing.id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: registry.folder(of: staying.id).path))
        XCTAssertEqual(actionChanges, 2)
        let storedAfter = await storedSize(of: storing, in: profile)
        XCTAssertEqual(storedAfter, 0)
        XCTAssertEqual(runtime.controller(forProfile: profile)?.extensionContexts.map(\.uniqueIdentifier),
                       [staying.contextIdentifier])
    }

    func testTearDown_dropsTheControllerAndTheNextOneIsNew() async throws {
        try save([installed(in: [profile])])
        let runtime = makeRuntime()
        await runtime.start().value
        let first = try XCTUnwrap(runtime.controller(forProfile: profile))

        await runtime.totusTearDownWebViews(ofProfile: profile)

        XCTAssertTrue(first.extensionContexts.isEmpty)
        let second = try XCTUnwrap(runtime.controller(forProfile: profile))
        XCTAssertFalse(second === first)
        XCTAssertEqual(second.extensionContexts.count, 1)
    }

    func testRemoveTabs_deletesWhatTheExtensionsStoredAndTakesTheProfileOut() async throws {
        let storing = installed(in: [profile, otherProfile], background: Self.storingBackground)
        try save([storing])
        let runtime = makeRuntime()
        await runtime.start().value
        XCTAssertEqual(runtime.totusTabProfileIDs(), [profile, otherProfile])
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        let firstRead = try await readBack(in: controller, context: XCTUnwrap(controller.extensionContexts.first))
        XCTAssertEqual(firstRead, "(empty)")
        await printRecords(of: profile, label: "before removal")

        await runtime.totusRemoveTabs(ofProfile: profile)

        await printRecords(of: profile, label: "after removal")
        let check = WKWebExtensionController(configuration: .init(identifier: profile))
        let webExtension = try await WKWebExtension(resourceBaseURL: registry.folder(of: storing.id))
        let context = TotusExtensionRuntime.context(for: storing, webExtension: webExtension)
        try check.load(context)
        let secondRead = await readBack(in: check, context: context)
        XCTAssertEqual(secondRead, "(empty)", "What the extension stored for the deleted profile is gone")
        try check.unload(context)
        XCTAssertEqual(runtime.list.extensions.map(\.profileIDs), [[otherProfile]])
        XCTAssertEqual(try registry.load().extensions.map(\.profileIDs), [[otherProfile]])
        XCTAssertEqual(runtime.totusTabProfileIDs(), [otherProfile])
    }

    /// Starts the background, which reads `value` from `storage.local`, stores its own and sends what it read.
    private func readBack(in controller: WKWebExtensionController, context: WKWebExtensionContext) async -> String? {
        let arrived = expectation(description: "The background sends what it read")
        let collector = TotusRuntimeMessageCollector(expectation: arrived)
        controller.delegate = collector
        Task { @MainActor in try? await context.loadBackgroundContent() }
        await fulfillment(of: [arrived], timeout: 30)
        controller.delegate = nil
        return collector.messages.first?["read"] as? String
    }

    private func storedSize(of installed: TotusInstalledExtension, in profileID: UUID) async -> Int {
        let controller = WKWebExtensionController(configuration: .init(identifier: profileID))
        let records = await controller.dataRecords(ofTypes: TotusExtensionRuntime.dataTypes)
        return records.first { $0.uniqueIdentifier == installed.contextIdentifier }?.totalSizeInBytes ?? 0
    }

    private func printRecords(of profileID: UUID, label: String) async {
        let controller = WKWebExtensionController(configuration: .init(identifier: profileID))
        let records = await controller.dataRecords(ofTypes: TotusExtensionRuntime.dataTypes)
        let sizes = records.map { "\($0.uniqueIdentifier) \($0.totalSizeInBytes) bytes" }
        print("TOTUS-EXTENSION-RUNTIME records \(label): \(sizes)")
    }

    // MARK: - Helpers

    private static let proxied = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: true, usesProxy: true)
    private static let storingBackground = """
        (async () => {
          const stored = await browser.storage.local.get("value");
          await browser.storage.local.set({ value: "stored" });
          const read = typeof stored.value === "string" ? stored.value : "(empty)";
          await browser.runtime.sendNativeMessage("totus.tests", { read });
        })();
        """

    private func makeRuntime() -> TotusExtensionRuntime {
        TotusExtensionRuntime(registry: registry,
                              profileSetup: { [unowned self] profileID in
                                  setups[profileID] ?? TotusExtensionProfileSetup(dataStore: .nonPersistent(),
                                                                                  preferences: WKPreferences(),
                                                                                  switchesLeftOn: [])
                              },
                              reloadProfiles: { [unowned self] profileIDs, change in
                                  reloads.append(profileIDs)
                                  change()
                              },
                              delegate: nil,
                              actionsDidChange: { [unowned self] in actionChanges += 1 })
    }

    private func installed(in profiles: Set<UUID>,
                           background: String = "",
                           options: Bool = false) -> TotusInstalledExtension {
        TotusInstalledExtension(id: UUID(),
                                source: .file,
                                storeID: nil,
                                name: "Totus runtime check",
                                version: "1.0",
                                manifestVersion: 3,
                                isEnabled: true,
                                profileIDs: profiles,
                                runsInPrivateTabs: false,
                                grantedPermissions: ["storage", "nativeMessaging"],
                                grantedHostPatterns: [],
                                installedAt: Date(timeIntervalSince1970: 1_800_000_000))
            .withBackground(background, options: options, registry: registry)
    }

    private func save(_ extensions: [TotusInstalledExtension]) throws {
        try registry.save(TotusExtensionList(version: 1, extensions: extensions))
    }
}

private extension TotusInstalledExtension {
    /// Writes the extension's files into its folder, with `background` as its background script, and an options
    /// page when `options` is true.
    func withBackground(_ background: String, options: Bool, registry: TotusExtensionRegistry) -> TotusInstalledExtension {
        let folder = registry.folder(of: id)
        var manifest: [String: Any] = [
            "manifest_version": 3,
            "name": name,
            "version": version,
            "permissions": ["storage", "nativeMessaging"],
            "host_permissions": ["*://example.com/*"],
            "background": ["scripts": ["background.js"], "persistent": false],
        ]
        if options {
            manifest["options_ui"] = ["page": "options.html"]
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            try Data(background.utf8).write(to: folder.appendingPathComponent("background.js"))
            if options {
                try Data("<!DOCTYPE html>\n".utf8).write(to: folder.appendingPathComponent("options.html"))
            }
        } catch {
            XCTFail("Could not write the extension: \(error)")
        }
        return self
    }
}

@MainActor
private final class TotusRuntimeMessageCollector: NSObject, WKWebExtensionControllerDelegate {
    private let expectation: XCTestExpectation
    private(set) var messages: [[String: Any]] = []

    init(expectation: XCTestExpectation) {
        self.expectation = expectation
        expectation.assertForOverFulfill = false
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        sendMessage message: Any,
        toApplicationWithIdentifier applicationIdentifier: String?,
        for extensionContext: WKWebExtensionContext,
        replyHandler: @escaping (Any?, (any Error)?) -> Void
    ) {
        messages.append(message as? [String: Any] ?? ["unexpected": String(describing: message)])
        replyHandler(nil, nil)
        expectation.fulfill()
    }
}
