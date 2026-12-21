// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusExtensionCompatibilityTests: XCTestCase {
    private typealias Rewrite = TotusExtensionBackgroundRewrite

    func testNotes_blockingWebRequestUnsupportedPermissionsAndAWorkerRunAsAPage() throws {
        let manifest = try Self.manifest(permissions: #"["webRequest", "webRequestBlocking", "tabs", "debugger"]"#)
        let rewritten = Rewrite.Result(manifest: Data(), addedFiles: [:], scripts: [Rewrite.shimPath, "sw.js"])

        let compatibility = TotusExtensionCompatibility(manifest: manifest,
                                                        recognizedPermissions: ["webRequest", "tabs"],
                                                        rewrite: .success(rewritten))

        XCTAssertEqual(compatibility.notes, [.blockingWebRequest, .unsupportedPermissions(["debugger"]), .backgroundAsPage])
        XCTAssertTrue(compatibility.canInstall)
    }

    func testNotes_noneForAnExtensionWebKitRunsAsItIs() throws {
        let manifest = try Self.manifest(permissions: #"["storage"]"#)
        let onlyPreferenceDropped = Rewrite.Result(manifest: Data(), addedFiles: [:], scripts: ["a.js"])

        let unchanged = TotusExtensionCompatibility(manifest: manifest,
                                                    recognizedPermissions: ["storage"],
                                                    rewrite: .success(nil))
        let preferenceDropped = TotusExtensionCompatibility(manifest: manifest,
                                                            recognizedPermissions: ["storage"],
                                                            rewrite: .success(onlyPreferenceDropped))

        XCTAssertEqual(unchanged.notes, [])
        XCTAssertEqual(preferenceDropped.notes, [])
    }

    func testABackgroundMadeToKeepRunning_saysItStopsWhenIdle() throws {
        let rewritten = Rewrite.Result(manifest: Data(), addedFiles: [:], scripts: ["a.js"], madeNonPersistent: true)

        let compatibility = TotusExtensionCompatibility(manifest: try Self.manifest(permissions: "[]"),
                                                        recognizedPermissions: [],
                                                        rewrite: .success(rewritten))

        XCTAssertEqual(compatibility.notes, [.backgroundStopsWhenIdle])
        XCTAssertTrue(compatibility.canInstall)
    }

    func testABackgroundThatCannotRun_cannotBeInstalled() throws {
        let error = Rewrite.Error.dynamicImport(file: "sw.js", call: "path")

        let compatibility = TotusExtensionCompatibility(manifest: try Self.manifest(permissions: "[]"),
                                                        recognizedPermissions: [],
                                                        rewrite: .failure(error))

        XCTAssertEqual(compatibility.notes, [.backgroundCannotRun(error)])
        XCTAssertFalse(compatibility.canInstall)
    }

    func testText_ofEachNote() {
        let unsupported = TotusExtensionCompatibility.text(of: .unsupportedPermissions(["debugger", "proxy"]))

        XCTAssertEqual(unsupported, String(format: TotusStrings.Extensions.unsupportedPermissions,
                                           "debugger" + TotusStrings.Extensions.listSeparator + "proxy"))
        XCTAssertEqual(TotusExtensionCompatibility.text(of: .blockingWebRequest), TotusStrings.Extensions.blockingWebRequest)
        XCTAssertEqual(TotusExtensionCompatibility.text(of: .backgroundAsPage), TotusStrings.Extensions.backgroundAsPage)
        XCTAssertEqual(TotusExtensionCompatibility.text(of: .backgroundStopsWhenIdle),
                       TotusStrings.Extensions.backgroundStopsWhenIdle)
        XCTAssertEqual(TotusExtensionCompatibility.text(of: .backgroundCannotRun(.tooManyImports)),
                       TotusStrings.Extensions.backgroundCannotRun)
    }

    private static func manifest(permissions: String) throws -> TotusExtensionManifest {
        let json = #"{"manifest_version": 3, "name": "Test", "version": "1.0", "permissions": \#(permissions)}"#
        return try TotusExtensionManifest(data: Data(json.utf8))
    }
}
