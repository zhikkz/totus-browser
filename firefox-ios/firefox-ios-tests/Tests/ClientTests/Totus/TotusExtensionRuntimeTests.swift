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
    private let profile = UUID()
    private let otherProfile = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionRuntime-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        setups = [:]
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
        try save([installed(in: [profile, otherProfile], background: Self.storingBackground)])
        let runtime = makeRuntime()
        await runtime.start().value
        XCTAssertEqual(runtime.totusTabProfileIDs(), [profile, otherProfile])
        let controller = try XCTUnwrap(runtime.controller(forProfile: profile))
        let context = try XCTUnwrap(controller.extensionContexts.first)
        let stored = expectation(description: "The background stores a value")
        let collector = TotusRuntimeMessageCollector(expectation: stored)
        controller.delegate = collector
        Task { @MainActor in try? await context.loadBackgroundContent() }
        await fulfillment(of: [stored], timeout: 30)
        let before = await controller.dataRecords(ofTypes: [.local])
        print("TOTUS-EXTENSION-RUNTIME records before removal: \(before.map(\.uniqueIdentifier))")
        XCTAssertFalse(before.isEmpty)

        await runtime.totusRemoveTabs(ofProfile: profile)

        let check = WKWebExtensionController(configuration: .init(identifier: profile))
        let after = await check.dataRecords(ofTypes: TotusExtensionRuntime.dataTypes)
        XCTAssertEqual(after.map(\.uniqueIdentifier), [])
        XCTAssertEqual(runtime.list.extensions.map(\.profileIDs), [[otherProfile]])
        XCTAssertEqual(try registry.load().extensions.map(\.profileIDs), [[otherProfile]])
        XCTAssertEqual(runtime.totusTabProfileIDs(), [otherProfile])
    }

    // MARK: - Helpers

    private static let proxied = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: true, usesProxy: true)
    private static let storingBackground = """
        browser.storage.local.set({ value: "stored" })
          .then(() => browser.runtime.sendNativeMessage("totus.tests", { stored: true }));
        """

    private func makeRuntime() -> TotusExtensionRuntime {
        TotusExtensionRuntime(registry: registry, profileSetup: { [unowned self] profileID in
            setups[profileID] ?? TotusExtensionProfileSetup(dataStore: .nonPersistent(),
                                                            preferences: WKPreferences(),
                                                            switchesLeftOn: [])
        })
    }

    private func installed(in profiles: Set<UUID>, background: String = "") -> TotusInstalledExtension {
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
            .withBackground(background, registry: registry)
    }

    private func save(_ extensions: [TotusInstalledExtension]) throws {
        try registry.save(TotusExtensionList(version: 1, extensions: extensions))
    }
}

private extension TotusInstalledExtension {
    /// Writes the extension's files into its folder, with `background` as its background script.
    func withBackground(_ background: String, registry: TotusExtensionRegistry) -> TotusInstalledExtension {
        let folder = registry.folder(of: id)
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": name,
            "version": version,
            "permissions": ["storage", "nativeMessaging"],
            "host_permissions": ["*://example.com/*"],
            "background": ["scripts": ["background.js"], "persistent": false],
        ]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            try Data(background.utf8).write(to: folder.appendingPathComponent("background.js"))
        } catch {
            XCTFail("Could not write the extension: \(error)")
        }
        return self
    }
}

@MainActor
private final class TotusRuntimeMessageCollector: NSObject, WKWebExtensionControllerDelegate {
    private let expectation: XCTestExpectation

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
        replyHandler(nil, nil)
        expectation.fulfill()
    }
}
