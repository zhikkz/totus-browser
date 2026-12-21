// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusExtensionManifestTests: XCTestCase {
    func testInit_readsAChromeManifestVersion3() throws {
        let manifest = try parse("""
        {
          "manifest_version": 3,
          "name": "Blocker",
          "version": "1.2.3",
          "background": { "service_worker": "sw.js", "type": "module" },
          "permissions": ["storage", "declarativeNetRequest", "offscreen", "storage", "https://ignored.example/*"],
          "optional_permissions": ["tabs"],
          "host_permissions": ["<all_urls>"],
          "optional_host_permissions": ["https://*.example.com/*"]
        }
        """)

        XCTAssertEqual(manifest.manifestVersion, 3)
        XCTAssertEqual(manifest.name, "Blocker")
        XCTAssertEqual(manifest.version, "1.2.3")
        XCTAssertEqual(manifest.background, .serviceWorker("sw.js"))
        XCTAssertTrue(manifest.backgroundUsesModules)
        XCTAssertEqual(manifest.apiPermissions, ["storage", "declarativeNetRequest", "offscreen", "tabs"])
        XCTAssertEqual(manifest.hostPatterns, ["<all_urls>", "https://*.example.com/*"])
        XCTAssertNil(manifest.geckoID)
    }

    func testInit_readsAFirefoxManifestVersion2() throws {
        let manifest = try parse("""
        {
          "manifest_version": 2,
          "name": "__MSG_extensionName__",
          "version": "2024.1",
          "background": { "scripts": ["lib.js", "background.js"], "persistent": false },
          "permissions": ["webRequest", "webRequestBlocking", "<all_urls>", "http://*/*"],
          "browser_specific_settings": { "gecko": { "id": "addon@example.org" } }
        }
        """)

        XCTAssertEqual(manifest.background, .scripts(["lib.js", "background.js"]))
        XCTAssertFalse(manifest.backgroundUsesModules)
        XCTAssertEqual(manifest.apiPermissions, ["webRequest", "webRequestBlocking"])
        XCTAssertEqual(manifest.hostPatterns, ["<all_urls>", "http://*/*"])
        XCTAssertTrue(manifest.usesBlockingWebRequest)
        XCTAssertEqual(manifest.geckoID, "addon@example.org")
    }

    func testInit_readsTheOlderApplicationsKeyForTheGeckoID() throws {
        let manifest = try parse("""
        { "manifest_version": 2, "name": "A", "version": "1", "applications": { "gecko": { "id": "{1234}" } } }
        """)
        XCTAssertEqual(manifest.geckoID, "{1234}")
        XCTAssertEqual(manifest.background, .none)
    }

    func testInit_acceptsCommentsAndTrailingCommasLikeChrome() throws {
        let manifest = try parse("""
        {
          // Chrome allows comments.
          "manifest_version": 3,
          "name": "Commented",
          "version": "1",
        }
        """)
        XCTAssertEqual(manifest.name, "Commented")
    }

    func testBackground_followsWebKitsOrder() throws {
        let both = """
        { "page": "background.html", "scripts": ["a.js"], "service_worker": "sw.js" }
        """
        XCTAssertEqual(try parse(manifest(background: both)).background, .page("background.html"))

        let scriptsAndWorker = """
        { "scripts": ["a.js"], "service_worker": "sw.js" }
        """
        XCTAssertEqual(try parse(manifest(background: scriptsAndWorker)).background, .scripts(["a.js"]))

        let preferWorker = """
        { "scripts": ["a.js"], "service_worker": "sw.js", "preferred_environment": ["service_worker", "document"] }
        """
        XCTAssertEqual(try parse(manifest(background: preferWorker)).background, .serviceWorker("sw.js"))

        let workerScripts = """
        { "scripts": ["a.js"], "preferred_environment": "service_worker" }
        """
        XCTAssertEqual(try parse(manifest(background: workerScripts)).background, .serviceWorkerScripts(["a.js"]))

        let preferDocument = """
        { "page": "", "scripts": ["a.js"], "service_worker": "sw.js", "preferred_environment": ["unknown", "document"] }
        """
        XCTAssertEqual(try parse(manifest(background: preferDocument)).background, .scripts(["a.js"]))

        let empty = """
        { "scripts": [], "preferred_environment": "document" }
        """
        XCTAssertEqual(try parse(manifest(background: empty)).background, .none)
    }

    func testUnsupportedPermissions_areTheOnesWebKitDidNotRecognize() throws {
        let manifest = try parse("""
        {
          "manifest_version": 2,
          "name": "A",
          "version": "1",
          "permissions": ["storage", "webRequest", "webRequestBlocking", "downloads", "<all_urls>"]
        }
        """)
        let recognized: Set<String> = ["storage", "webRequest"]
        XCTAssertEqual(manifest.unsupportedPermissions(recognizedByWebKit: recognized), ["webRequestBlocking", "downloads"])
    }

    func testInit_refusesWhatIsNotAManifest() {
        XCTAssertThrowsError(try parse("<html></html>")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .notJSON)
        }
        XCTAssertThrowsError(try parse("[1, 2]")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .notJSON)
        }
        XCTAssertThrowsError(try parse("{ \"name\": \"A\", \"version\": \"1\" }")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .missingKey("manifest_version"))
        }
        XCTAssertThrowsError(try parse("{ \"manifest_version\": 4, \"name\": \"A\", \"version\": \"1\" }")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .unsupportedManifestVersion(4))
        }
        XCTAssertThrowsError(try parse("{ \"manifest_version\": 3, \"name\": \"\", \"version\": \"1\" }")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .missingKey("name"))
        }
        XCTAssertThrowsError(try parse("{ \"manifest_version\": 3, \"name\": \"A\" }")) { error in
            XCTAssertEqual(error as? TotusExtensionManifest.Error, .missingKey("version"))
        }
    }

    private func manifest(background: String) -> String {
        "{ \"manifest_version\": 3, \"name\": \"A\", \"version\": \"1\", \"background\": \(background) }"
    }

    private func parse(_ json: String) throws -> TotusExtensionManifest {
        try TotusExtensionManifest(data: Data(json.utf8))
    }
}
