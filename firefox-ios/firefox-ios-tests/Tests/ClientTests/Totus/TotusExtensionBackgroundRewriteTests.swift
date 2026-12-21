// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusExtensionBackgroundRewriteTests: XCTestCase {
    private typealias Rewrite = TotusExtensionBackgroundRewrite

    func testRewrite_aServiceWorker_becomesTheLastBackgroundScriptAfterTheShimAndItsImports() throws {
        let files = [
            "js/background.js": """
                // importScripts(commentedOut) is ignored, and so is "https://example.test//importScripts(x)"
                /* importScripts(alsoIgnored) */
                importScripts("lib/a.js", '../shared/b.js');
                importScripts();
                self.addEventListener("install", () => self.skipWaiting());
                """,
            "js/lib/a.js": "importScripts('c.js', '/shared/b.js');",
            "js/lib/c.js": "var c = 1;",
            "shared/b.js": "importScripts('../js/lib/a.js');",
        ]

        let result = try XCTUnwrap(rewrite(Self.manifest(background: #"{"service_worker": "js/background.js"}"#), files))
        let background = try backgroundOf(result.manifest)

        let expected = [Rewrite.shimPath, "js/lib/c.js", "shared/b.js", "js/lib/a.js", "js/background.js"]
        XCTAssertEqual(result.scripts, expected)
        XCTAssertEqual(background["scripts"] as? [String], expected)
        XCTAssertEqual(background["persistent"] as? Bool, false)
        XCTAssertEqual(background["service_worker"] as? String, "js/background.js")
        XCTAssertEqual(result.addedFiles, [Rewrite.shimPath: Data(Rewrite.shim.utf8)])
        let backgroundWebKitRuns = try TotusExtensionManifest(data: result.manifest).background
        XCTAssertEqual(backgroundWebKitRuns, .scripts(expected), "WebKit now runs a background page")
    }

    func testRewrite_aModuleWorker_keepsItsTypeAndIsNotScannedForImports() throws {
        let files = ["background.js": "import { start } from './start.js'; importScripts(dynamic());"]
        let manifest = Self.manifest(background: #"{"service_worker": "background.js", "type": "module"}"#)

        let result = try XCTUnwrap(rewrite(manifest, files))
        let background = try backgroundOf(result.manifest)

        XCTAssertEqual(result.scripts, [Rewrite.shimPath, "background.js"])
        XCTAssertEqual(background["type"] as? String, "module")
    }

    func testRewrite_aPreferredServiceWorkerWithScripts_onlyDropsThePreference() throws {
        let manifest = Self.manifest(
            background: #"{"scripts": ["a.js"], "service_worker": "sw.js", "preferred_environment": "service_worker"}"#
        )
        let withoutWorker = Self.manifest(
            background: #"{"scripts": ["a.js"], "preferred_environment": ["service_worker"]}"#
        )

        let rewritten = try XCTUnwrap(rewrite(withoutWorker, [:]))
        let worker = try XCTUnwrap(rewrite(manifest, ["sw.js": "var x;"]))

        XCTAssertEqual(rewritten.scripts, ["a.js"])
        XCTAssertEqual(rewritten.addedFiles, [:])
        XCTAssertNil(try backgroundOf(rewritten.manifest)["preferred_environment"])
        XCTAssertEqual(worker.scripts, ["a.js"], "The scripts the extension has for a background page are kept")
        XCTAssertEqual(worker.addedFiles, [:])
        XCTAssertNil(try backgroundOf(worker.manifest)["preferred_environment"])
    }

    func testRewrite_aBackgroundPageOrScriptsOrNone_needsNoChange() throws {
        XCTAssertNil(try rewrite(Self.manifest(background: #"{"page": "background.html"}"#), [:]))
        XCTAssertNil(try rewrite(Self.manifest(background: #"{"scripts": ["a.js"], "service_worker": "sw.js"}"#), [:]))
        XCTAssertNil(try rewrite(Self.manifest(background: nil), [:]))
    }

    func testRewrite_aBackgroundMadeToKeepRunning_stopsWhenIdle() throws {
        let leftOut = Self.manifest(background: #"{"scripts": ["a.js"]}"#, version: 2)
        let page = Self.manifest(background: #"{"page": "background.html", "persistent": true}"#, version: 2)
        let workerWithScripts = Self.manifest(background: #"{"scripts": ["a.js"], "persistent": true}"#)

        for manifest in [leftOut, page, workerWithScripts] {
            let result = try XCTUnwrap(rewrite(manifest, [:]))
            XCTAssertTrue(result.madeNonPersistent)
            XCTAssertEqual(try backgroundOf(result.manifest)["persistent"] as? Bool, false)
            XCTAssertEqual(result.addedFiles, [:])
        }
        let scripts = try XCTUnwrap(rewrite(leftOut, [:]))
        XCTAssertEqual(scripts.scripts, ["a.js"])
        XCTAssertEqual(try backgroundOf(scripts.manifest)["scripts"] as? [String], ["a.js"])
        XCTAssertNil(try rewrite(Self.manifest(background: #"{"scripts": ["a.js"], "persistent": false}"#, version: 2), [:]))
    }

    func testRewrite_whatCannotRun_isAnError() {
        let manifest = Self.manifest(background: #"{"service_worker": "sw.js"}"#)

        XCTAssertThrowsError(try rewrite(manifest, [:])) {
            XCTAssertEqual($0 as? Rewrite.Error, .missingFile("sw.js"))
        }
        XCTAssertThrowsError(try rewrite(manifest, ["sw.js": "importScripts(base + 'a.js');"])) {
            XCTAssertEqual($0 as? Rewrite.Error, .dynamicImport(file: "sw.js", call: "base + 'a.js'"))
        }
        XCTAssertThrowsError(try rewrite(manifest, ["sw.js": "importScripts('https://cdn.example.test/a.js');"])) {
            XCTAssertEqual($0 as? Rewrite.Error, .dynamicImport(file: "sw.js", call: "'https://cdn.example.test/a.js'"))
        }
        XCTAssertThrowsError(try rewrite(manifest, ["sw.js": "importScripts('../outside.js');"])) {
            XCTAssertEqual($0 as? Rewrite.Error, .dynamicImport(file: "sw.js", call: "'../outside.js'"))
        }
        XCTAssertThrowsError(try rewrite(manifest, ["sw.js": "importScripts('missing.js');"])) {
            XCTAssertEqual($0 as? Rewrite.Error, .missingFile("missing.js"))
        }
        XCTAssertThrowsError(try rewrite(Data("{".utf8), [:])) {
            XCTAssertEqual($0 as? Rewrite.Error, .notJSON)
        }
    }

    func testRewrite_tooManyImports_isAnError() {
        var files = ["sw.js": (0...Rewrite.maximumImports).map { "importScripts('f\($0).js');" }.joined(separator: "\n")]
        for index in 0...Rewrite.maximumImports {
            files["f\(index).js"] = ""
        }

        XCTAssertThrowsError(try rewrite(Self.manifest(background: #"{"service_worker": "sw.js"}"#), files)) {
            XCTAssertEqual($0 as? Rewrite.Error, .tooManyImports)
        }
    }

    func testNormalize_resolvesAgainstTheDirectoryOrTheRootAndStaysInside() {
        XCTAssertEqual(Rewrite.normalize("a.js", relativeTo: ""), "a.js")
        XCTAssertEqual(Rewrite.normalize("./lib/../b.js", relativeTo: "js"), "js/b.js")
        XCTAssertEqual(Rewrite.normalize("/root.js", relativeTo: "js/deep"), "root.js")
        XCTAssertNil(Rewrite.normalize("../../escape.js", relativeTo: "js"))
        XCTAssertNil(Rewrite.normalize("chrome-extension://id/a.js", relativeTo: ""))
        XCTAssertNil(Rewrite.normalize("a.js?v=1", relativeTo: ""))
        XCTAssertNil(Rewrite.normalize(".", relativeTo: ""))
    }

    func testLiteralArguments_onlyPlainStringLiterals() {
        XCTAssertEqual(Rewrite.literalArguments(of: #" "a.js" , 'b.js' "#), ["a.js", "b.js"])
        XCTAssertEqual(Rewrite.literalArguments(of: ""), [])
        XCTAssertNil(Rewrite.literalArguments(of: "`a.js`"))
        XCTAssertNil(Rewrite.literalArguments(of: #""a\".js""#))
        XCTAssertNil(Rewrite.literalArguments(of: #""a.js' "#))
        XCTAssertNil(Rewrite.literalArguments(of: "path"))
    }

    // MARK: - Helpers

    private func rewrite(_ manifest: Data, _ files: [String: String]) throws -> Rewrite.Result? {
        try Rewrite.rewrite(manifest: manifest) { files[$0].map { Data($0.utf8) } }
    }

    private func backgroundOf(_ manifest: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: manifest) as? [String: Any]
        return try XCTUnwrap(object?["background"] as? [String: Any])
    }

    private static func manifest(background: String?, version: Int = 3) -> Data {
        let backgroundEntry = background.map { #", "background": \#($0)"# } ?? ""
        return Data(#"{"manifest_version": \#(version), "name": "Test", "version": "1.0"\#(backgroundEntry)}"#.utf8)
    }
}
