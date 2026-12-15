// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import XCTest

@testable import Client

/// M5's first checks, in the real WebKit: whether an extension's `storage.local` is kept apart per controller
/// identifier (one controller per profile), and whether a background starts as `scripts` and as a service worker.
@MainActor
final class TotusWebExtensionEvaluationTests: XCTestCase {
    private static let contextIdentifier = "io.github.zhikkz.totus.tests.storage"
    private var directories: [URL] = []

    override func setUp() async throws {
        try await super.setUp()
        directories = []
    }

    override func tearDown() async throws {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        directories = []
        try await super.tearDown()
    }

    func testStorageLocal_isSeparatePerControllerIdentifierAndKeptAcrossLoads() async throws {
        let first = UUID()
        let second = UUID()

        let firstRun = try await run(makeExtension(background: .scripts, value: "first"), controller: first)
        print("TOTUS-EXTENSION-STORAGE first \(firstRun.summary)")
        let firstMessage = try XCTUnwrap(firstRun.message, firstRun.summary)
        XCTAssertEqual(firstMessage["error"] as? String, "", firstRun.summary)
        XCTAssertEqual(firstMessage["read"] as? String, "(empty)", "A new controller identifier starts empty")

        let secondRun = try await run(makeExtension(background: .scripts, value: "second"), controller: second)
        print("TOTUS-EXTENSION-STORAGE second \(secondRun.summary)")
        let secondMessage = try XCTUnwrap(secondRun.message, secondRun.summary)
        XCTAssertEqual(
            secondMessage["read"] as? String,
            "(empty)",
            "Another controller identifier does not see the first one's storage"
        )

        let againRun = try await run(makeExtension(background: .scripts, value: "again"), controller: first)
        print("TOTUS-EXTENSION-STORAGE again \(againRun.summary)")
        let againMessage = try XCTUnwrap(againRun.message, againRun.summary)
        XCTAssertEqual(againMessage["read"] as? String, "first", "The same identifier reads what it stored before")
    }

    func testBackground_reportsWhetherAServiceWorkerBackgroundStarts() async throws {
        let outcome = try await run(makeExtension(background: .serviceWorker, value: "worker"), controller: UUID())
        print("TOTUS-EXTENSION-SERVICE-WORKER \(outcome.summary)")
    }

    // MARK: - Helpers

    private enum Background {
        case scripts
        case serviceWorker
    }

    private func makeExtension(background: Background, value: String) async throws -> WKWebExtension {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtension-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)

        let backgroundEntry: [String: Any] = switch background {
        case .scripts: ["scripts": ["background.js"], "persistent": false]
        case .serviceWorker: ["service_worker": "background.js"]
        }
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Totus storage check",
            "version": "1.0",
            "permissions": ["storage", "nativeMessaging"],
            "background": backgroundEntry,
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest)
        try manifestData.write(to: directory.appendingPathComponent("manifest.json"))
        try Data(Self.backgroundScript(value: value).utf8).write(to: directory.appendingPathComponent("background.js"))
        return try await WKWebExtension(resourceBaseURL: directory)
    }

    /// Reads `value` from `storage.local`, stores its own value, and sends what it read to the app.
    private static func backgroundScript(value: String) -> String {
        """
        (async () => {
          const report = { read: "(empty)", error: "" };
          try {
            const stored = await browser.storage.local.get("value");
            if (typeof stored.value === "string") { report.read = stored.value; }
            await browser.storage.local.set({ value: "\(value)" });
          } catch (error) {
            report.error = String(error);
          }
          await browser.runtime.sendNativeMessage("totus.tests", report);
        })();
        """
    }

    private func run(_ webExtension: WKWebExtension, controller identifier: UUID) async throws -> TotusExtensionRun {
        let configuration = WKWebExtensionController.Configuration(identifier: identifier)
        let controller = WKWebExtensionController(configuration: configuration)
        let messageArrived = XCTestExpectation(description: "The background sends what it read")
        let collector = TotusExtensionMessageCollector(expectation: messageArrived)
        controller.delegate = collector

        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = Self.contextIdentifier
        context.setPermissionStatus(.grantedExplicitly, for: .storage)
        context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)
        try controller.load(context)

        var backgroundError: String?
        do {
            try await context.loadBackgroundContent()
        } catch {
            backgroundError = String(describing: error)
        }
        let result = await XCTWaiter().fulfillment(of: [messageArrived], timeout: 60)
        let outcome = TotusExtensionRun(
            message: result == .completed ? collector.messages.first : nil,
            backgroundError: backgroundError,
            errors: (webExtension.errors + context.errors).map { String(describing: $0) }
        )
        try controller.unload(context)
        return outcome
    }
}

private struct TotusExtensionRun {
    let message: [String: Any]?
    let backgroundError: String?
    let errors: [String]

    var summary: String {
        let read = message.map { "message \($0)" } ?? "no message"
        return "\(read); background error: \(backgroundError ?? "none"); errors: \(errors)"
    }
}

@MainActor
private final class TotusExtensionMessageCollector: NSObject, WKWebExtensionControllerDelegate {
    private let expectation: XCTestExpectation
    private(set) var messages: [[String: Any]] = []

    init(expectation: XCTestExpectation) {
        self.expectation = expectation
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
