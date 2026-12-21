// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusExtensionControllerDelegateTests: XCTestCase {
    private let work = UUID()
    private var directory = FileManager.default.temporaryDirectory
    private var asked: [TotusExtensionPermissionRequest] = []
    private var answer = true
    private var grantedPermissions: [Set<String>] = []
    private var grantedPatterns: [Set<String>] = []
    private var managers: [TotusRecordingTabManager] = []

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionDelegate-\(UUID().uuidString)", isDirectory: true)
        asked = []
        answer = true
        grantedPermissions = []
        grantedPatterns = []
        managers = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        managers = []
        try await super.tearDown()
    }

    func testRequest_listsWhatTheExtensionAsksFor() {
        let request = TotusExtensionPermissionRequest(extensionName: "Reader",
                                                      permissions: ["tabs", "storage"],
                                                      sites: ["example.org"])

        XCTAssertEqual(request.title, String(format: TotusStrings.Extensions.promptTitle, "Reader"))
        XCTAssertEqual(request.message, [
            String(format: TotusStrings.Extensions.promptPermissions, "tabs, storage"),
            String(format: TotusStrings.Extensions.promptSites, "example.org")
        ].joined(separator: "\n"))
    }

    func testHostPattern_ofAPage_isItsSite() throws {
        let page = try XCTUnwrap(URL(string: "https://news.example.org/today?id=1"))
        let file = try XCTUnwrap(URL(string: "file:///tmp/page.html"))

        XCTAssertEqual(TotusExtensionPermissionRequest.hostPattern(of: page), "https://news.example.org/*")
        XCTAssertNil(TotusExtensionPermissionRequest.hostPattern(of: file))
    }

    func testPromptForPermissions_whenAllowed_grantsAndKeepsThem() async throws {
        let context = try await makeContext()
        let subject = makeSubject()

        let (granted, expiry) = await subject.webExtensionController(WKWebExtensionController(),
                                                                     promptForPermissions: [.tabs],
                                                                     in: nil,
                                                                     for: context)

        XCTAssertEqual(granted, [.tabs])
        XCTAssertNil(expiry)
        XCTAssertEqual(asked, [TotusExtensionPermissionRequest(extensionName: "Totus prompt check",
                                                               permissions: ["tabs"],
                                                               sites: [])])
        XCTAssertEqual(grantedPermissions, [["tabs"]])
    }

    func testPromptForPermissions_whenRefused_grantsNothing() async throws {
        let context = try await makeContext()
        answer = false
        let subject = makeSubject()

        let (granted, _) = await subject.webExtensionController(WKWebExtensionController(),
                                                                promptForPermissions: [.tabs],
                                                                in: nil,
                                                                for: context)

        XCTAssertTrue(granted.isEmpty)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(grantedPermissions.isEmpty)
    }

    func testPromptForURLs_asksForTheSites_andKeepsThemAsPatterns() async throws {
        let context = try await makeContext()
        let subject = makeSubject()
        let page = try XCTUnwrap(URL(string: "https://example.org/page"))

        let (granted, _) = await subject.webExtensionController(WKWebExtensionController(),
                                                                promptForPermissionToAccess: [page],
                                                                in: nil,
                                                                for: context)

        XCTAssertEqual(granted, [page])
        XCTAssertEqual(asked.first?.sites, ["example.org"])
        XCTAssertEqual(grantedPatterns, [["https://example.org/*"]])
    }

    func testPromptForMatchPatterns_namesEverySiteAsOne() async throws {
        let context = try await makeContext()
        let subject = makeSubject()
        let everySite = try WKWebExtension.MatchPattern(string: "*://*/*")

        let (granted, _) = await subject.webExtensionController(WKWebExtensionController(),
                                                                promptForPermissionMatchPatterns: [everySite],
                                                                in: nil,
                                                                for: context)

        XCTAssertEqual(granted, [everySite])
        XCTAssertEqual(asked.first?.sites, [TotusStrings.Extensions.allSites])
        XCTAssertEqual(grantedPatterns, [["*://*/*"]])
    }

    func testOpenWindows_areThoseOfTheControllersProfile() async throws {
        DependencyHelperMock().bootstrapDependencies()
        defer { DependencyHelperMock().reset() }
        let manager = TotusRecordingTabManager(windowUUID: WindowUUID())
        managers = [manager]
        let tab = Tab(profile: makeProfile(), windowUUID: manager.windowUUID)
        tab.profileID = work
        manager.tabs = [tab]
        manager.selectedTab = tab
        let context = try await makeContext()
        let subject = makeSubject()

        let windows = subject.webExtensionController(WKWebExtensionController(configuration: .init(identifier: work)),
                                                     openWindowsFor: context)
        let unknown = subject.webExtensionController(WKWebExtensionController(configuration: .nonPersistent()),
                                                     openWindowsFor: context)

        XCTAssertEqual((windows as? [TotusExtensionWindow])?.map(\.key.profileID), [work])
        XCTAssertTrue(unknown.isEmpty)
    }

    // MARK: - Helpers

    private func makeSubject() -> TotusExtensionControllerDelegate {
        let tabs = TotusExtensionTabs(tabManagers: { [unowned self] in managers },
                                      controller: { _ in nil },
                                      activeWindow: { nil })
        return TotusExtensionControllerDelegate(
            tabs: tabs,
            ask: { [unowned self] request, _ in
                asked.append(request)
                return answer
            },
            recordGrants: { [unowned self] permissions, patterns, _ in
                if !permissions.isEmpty { grantedPermissions.append(permissions) }
                if !patterns.isEmpty { grantedPatterns.append(patterns) }
            }
        )
    }

    private func makeContext() async throws -> WKWebExtensionContext {
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Totus prompt check",
            "version": "1.0",
            "optional_permissions": ["tabs"],
            "optional_host_permissions": ["*://*/*"],
        ]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        return WKWebExtensionContext(for: webExtension)
    }
}
