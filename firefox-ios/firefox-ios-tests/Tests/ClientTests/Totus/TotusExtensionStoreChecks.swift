// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import XCTest

@testable import Client

/// The extension compatibility table (M5): installs real extensions from the stores the way the store button does,
/// and prints what each asks for, whether its background loads, and what it changes on a page. It reports instead of
/// failing, and runs only when `TOTUS_EXTENSION_CHECKS` is 1 (a CI run started by hand with `extension_checks`),
/// as it downloads from the stores.
@MainActor
final class TotusExtensionStoreChecks: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
    private var registry = TotusExtensionRegistry(directory: FileManager.default.temporaryDirectory)
    private let profile = UUID()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusExtensionStoreChecks-\(UUID().uuidString)", isDirectory: true)
        registry = TotusExtensionRegistry(directory: directory)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TOTUS_EXTENSION_CHECKS"] == "1",
                          "Downloads from the extension stores: only in a CI run started with extension_checks")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    func testUBlockOriginLiteFromTheChromeWebStore() async {
        await check("uBlock Origin Lite (Chrome)", .chromeWebStore(id: "ddkjiahejlhfcafbddmgiahcphecmpfh"))
    }

    func testUBlockOriginLiteFromFirefoxAddons() async {
        await check("uBlock Origin Lite (Firefox)", .firefoxAddons(slug: "ublock-origin-lite"))
    }

    func testDarkReaderFromTheChromeWebStore() async {
        await check("Dark Reader (Chrome)", .chromeWebStore(id: "eimadpbcbfnmbkopoojfekhnkhdbieeh"))
    }

    func testDarkReaderFromFirefoxAddons() async {
        await check("Dark Reader (Firefox)", .firefoxAddons(slug: "darkreader"))
    }

    func testSponsorBlockFromTheChromeWebStore() async {
        await check("SponsorBlock (Chrome)", .chromeWebStore(id: "mnjggcdmjocbbbhaepdhchncahnbgone"))
    }

    func testSponsorBlockFromFirefoxAddons() async {
        await check("SponsorBlock (Firefox)", .firefoxAddons(slug: "sponsorblock"))
    }

    func testBitwardenFromTheChromeWebStore() async {
        await check("Bitwarden (Chrome)", .chromeWebStore(id: "nngceckbapebfimnlniiiahkandclblb"))
    }

    func testBitwardenFromFirefoxAddons() async {
        await check("Bitwarden (Firefox)", .firefoxAddons(slug: "bitwarden-password-manager"))
    }

    func test1PasswordFromTheChromeWebStore() async {
        await check("1Password (Chrome)", .chromeWebStore(id: "aeblfdkhhhdcdjpifhhbdiojplfjncoa"))
    }

    func test1PasswordFromFirefoxAddons() async {
        await check("1Password (Firefox)", .firefoxAddons(slug: "1password-x-password-manager"))
    }

    // MARK: - Checking one extension

    private static let page = URL(string: "https://example.com/")
    private static let pageSummary = """
        return JSON.stringify({
          htmlAttributes: [...document.documentElement.attributes].map((attribute) => attribute.name),
          styles: document.querySelectorAll("style, link[rel=stylesheet]").length,
          scripts: document.scripts.length,
          elements: document.getElementsByTagName("*").length,
          credentialsGet: String(navigator.credentials && navigator.credentials.get).slice(0, 80),
        });
        """

    private func check(_ name: String, _ link: TotusExtensionStoreLink) async {
        var report = ["name": name]
        defer {
            let json = (try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])) ?? Data()
            print("TOTUS-EXTENSION-CHECK \(String(decoding: json, as: UTF8.self))")
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let package: Data
        do {
            package = try await TotusExtensionDownload.package(for: link) { try await session.data(for: $0) }
        } catch {
            report["download"] = "failed: \(error)"
            return
        }
        report["download"] = "\(package.count) bytes"

        let runtime = TotusExtensionRuntime(
            registry: registry,
            profileSetup: { _ in
                TotusExtensionProfileSetup(dataStore: .nonPersistent(), preferences: WKPreferences(), switchesLeftOn: [])
            },
            reloadProfiles: { _, change in change() },
            delegate: nil,
            actionsDidChange: {}
        )
        await runtime.start().value
        let installer = TotusExtensionInstaller(registry: registry, runtime: runtime)
        let draft: TotusExtensionDraft
        do {
            draft = try await installer.prepare(package: package, source: link.source, storeID: link.storeID)
        } catch {
            report["prepare"] = "failed: \(error)"
            return
        }
        report["extension"] = "\(draft.name) \(draft.version), manifest V\(draft.manifest.manifestVersion)"
        report["notes"] = draft.compatibility.notes.map(TotusExtensionCompatibility.text(of:)).joined(separator: " | ")
        report["permissions"] = draft.permissions.joined(separator: ", ")
        report["sites"] = TotusExtensionInstallModel.Details.sites(of: draft.hostPatterns).joined(separator: ", ")
        report["webKitErrors"] = Self.describe(draft.webExtension.errors)
        guard draft.compatibility.canInstall else {
            installer.discard(draft)
            let reasons = draft.compatibility.notes.compactMap { note -> String? in
                guard case .backgroundCannotRun(let error) = note else { return nil }
                return String(String(describing: error).prefix(300))
            }
            report["install"] = "refused: cannot run (\(reasons.joined(separator: " | ")))"
            return
        }
        do {
            try await installer.install(draft, inProfiles: [profile], runsInPrivateTabs: false)
        } catch {
            report["install"] = "failed: \(error)"
            return
        }
        guard let controller = runtime.controller(forProfile: profile),
              let context = controller.extensionContexts.first else {
            report["install"] = "no controller or context: \(runtime.loadErrors)"
            return
        }
        report["background"] = await loadBackground(of: context)
        report["action"] = context.action(for: nil).map { "label \($0.label), popup \($0.presentsPopup)" } ?? "none"
        report["optionsPage"] = context.optionsPageURL?.path ?? "none"
        report["contentScripts"] = String(context.hasInjectedContent)
        report["page"] = await pageSummary(with: controller)
        report["pageWithoutExtension"] = await pageSummary(with: nil)
        report["contextErrors"] = Self.describe(context.errors)
    }

    /// Starts the background without awaiting it, so a load that never finishes is reported instead of hanging.
    private func loadBackground(of context: WKWebExtensionContext) async -> String {
        let finished = XCTestExpectation(description: "The background finishes loading")
        let outcome = TotusStoreCheckOutcome()
        Task { @MainActor in
            do {
                try await context.loadBackgroundContent()
                outcome.text = "loaded"
            } catch {
                outcome.text = "failed: \(error)"
            }
            finished.fulfill()
        }
        _ = await XCTWaiter().fulfillment(of: [finished], timeout: 30)
        return outcome.text
    }

    /// What the page shows a few seconds after it loads, with the extension's controller or without one. With one, the
    /// page is an open and active tab, as in the app, so the extension's content scripts can reach its background.
    private func pageSummary(with controller: WKWebExtensionController?) async -> String {
        guard let page = Self.page else { return "no page" }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.webExtensionController = controller
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let tab = TotusStoreCheckTab(webView: webView)
        controller?.didOpenTab(tab)
        controller?.didActivateTab(tab, previousActiveTab: nil)
        defer { controller?.didCloseTab(tab, windowIsClosing: false) }
        webView.load(URLRequest(url: page))
        for _ in 0..<40 where webView.isLoading {
            try? await Task.sleep(for: .milliseconds(500))
        }
        try? await Task.sleep(for: .seconds(3))
        do {
            let summary = try await webView.callAsyncJavaScript(Self.pageSummary, contentWorld: .page)
            return summary as? String ?? "no summary"
        } catch {
            return "failed: \(error)"
        }
    }

    private static func describe(_ errors: [any Error]) -> String {
        errors.map { error in
            let nsError = error as NSError
            return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
        }
        .joined(separator: " | ")
    }
}

@MainActor
private final class TotusStoreCheckOutcome {
    var text = "did not finish in 30 seconds"
}

/// The page of a check, as the one selected tab.
@MainActor
private final class TotusStoreCheckTab: NSObject, WKWebExtensionTab {
    private let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        webView
    }

    func title(for context: WKWebExtensionContext) -> String? {
        webView.title
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        webView.url
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        !webView.isLoading
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        true
    }
}
