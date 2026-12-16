// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusExtensionStoreLinkTests: XCTestCase {
    private let chromeID = "ddkjiahejlhfcafbddmgiahcphecmpfh"

    func testInit_recognizesChromeWebStoreDetailPages() throws {
        let pages = [
            "https://chromewebstore.google.com/detail/ublock-origin-lite/\(chromeID)",
            "https://chromewebstore.google.com/detail/\(chromeID)?hl=zh-CN",
            "https://chromewebstore.google.com/detail/ublock-origin-lite/\(chromeID)/reviews",
            "https://chrome.google.com/webstore/detail/ublock-origin-lite/\(chromeID)",
        ]
        for page in pages {
            let url = try XCTUnwrap(URL(string: page))
            XCTAssertEqual(TotusExtensionStoreLink(url: url), .chromeWebStore(id: chromeID), page)
        }
    }

    func testInit_recognizesFirefoxAddonsPages() throws {
        let pages = [
            "https://addons.mozilla.org/zh-CN/firefox/addon/ublock-origin/",
            "https://addons.mozilla.org/firefox/addon/ublock-origin",
            "https://addons.mozilla.org/en-US/android/addon/ublock-origin/reviews/",
        ]
        for page in pages {
            let url = try XCTUnwrap(URL(string: page))
            XCTAssertEqual(TotusExtensionStoreLink(url: url), .firefoxAddons(slug: "ublock-origin"), page)
        }
    }

    func testInit_ignoresOtherPages() throws {
        let pages = [
            "http://chromewebstore.google.com/detail/ublock-origin-lite/\(chromeID)",
            "https://chromewebstore.google.com/category/extensions",
            "https://chromewebstore.google.com/detail/not-an-id",
            "https://chromewebstore.google.com/detail/ublock-origin-lite/\(chromeID.uppercased())",
            "https://chrome.google.com/webstore/category/extensions",
            "https://addons.mozilla.org/zh-CN/firefox/",
            "https://addons.mozilla.org/zh-CN/firefox/collections/a/b/addon/x",
            "https://addons.mozilla.org/zh-CN/firefox/addon/",
            "https://evil.example/detail/x/\(chromeID)",
            "https://chromewebstore.google.com.evil.example/detail/x/\(chromeID)",
        ]
        for page in pages {
            let url = try XCTUnwrap(URL(string: page))
            XCTAssertNil(TotusExtensionStoreLink(url: url), page)
        }
    }

    func testInit_fromAnInstalledExtension_isItsStorePage() {
        XCTAssertEqual(TotusExtensionStoreLink(source: .chromeWebStore, storeID: chromeID), .chromeWebStore(id: chromeID))
        XCTAssertEqual(TotusExtensionStoreLink(source: .firefoxAddons, storeID: "ublock-origin"),
                       .firefoxAddons(slug: "ublock-origin"))
        XCTAssertNil(TotusExtensionStoreLink(source: .file, storeID: chromeID))
        XCTAssertNil(TotusExtensionStoreLink(source: .chromeWebStore, storeID: nil))
        XCTAssertNil(TotusExtensionStoreLink(source: .chromeWebStore, storeID: "not-an-id"))
        XCTAssertNil(TotusExtensionStoreLink(source: .firefoxAddons, storeID: ""))
        XCTAssertNil(TotusExtensionStoreLink(source: .firefoxAddons, storeID: "../../evil"))
    }

    func testRequestURL_forTheChromeWebStoreAsksGooglesUpdateServiceForTheCRX() throws {
        let url = try XCTUnwrap(TotusExtensionStoreLink.chromeWebStore(id: chromeID).requestURL)
        XCTAssertEqual(
            url.absoluteString,
            "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=131.0.0.0"
                + "&acceptformat=crx2,crx3&x=id%3D\(chromeID)%26uc"
        )
    }

    func testRequestURL_forFirefoxAddonsAsksForTheAddonsDetails() throws {
        let url = try XCTUnwrap(TotusExtensionStoreLink.firefoxAddons(slug: "ublock-origin").requestURL)
        XCTAssertEqual(url.absoluteString, "https://addons.mozilla.org/api/v5/addons/addon/ublock-origin/")
    }

    func testIsChromeID() {
        XCTAssertTrue(TotusExtensionStoreLink.isChromeID(chromeID))
        XCTAssertFalse(TotusExtensionStoreLink.isChromeID(String(chromeID.dropLast())))
        XCTAssertFalse(TotusExtensionStoreLink.isChromeID(String(chromeID.dropLast()) + "q"))
        XCTAssertFalse(TotusExtensionStoreLink.isChromeID(""))
    }

    func testFirefoxAddonFile_readsTheCurrentFileAndItsSHA256() throws {
        let details = """
        {
          "slug": "ublock-origin",
          "current_version": {
            "version": "1.60.0",
            "file": {
              "url": "https://addons.mozilla.org/firefox/downloads/file/4359936/ublock_origin-1.60.0.xpi",
              "hash": "sha256:ABCDEF0123"
            }
          }
        }
        """
        let file = try TotusFirefoxAddonFile(details: Data(details.utf8))
        XCTAssertEqual(
            file.url.absoluteString,
            "https://addons.mozilla.org/firefox/downloads/file/4359936/ublock_origin-1.60.0.xpi"
        )
        XCTAssertEqual(file.sha256, "abcdef0123")
    }

    func testFirefoxAddonFile_withAnotherHashKind_hasNoSHA256() throws {
        let details = """
        { "current_version": { "file": { "url": "https://addons.mozilla.org/f.xpi", "hash": "sha1:abc" } } }
        """
        XCTAssertNil(try TotusFirefoxAddonFile(details: Data(details.utf8)).sha256)
    }

    func testFirefoxAddonFile_refusesAFileFromElsewhere() {
        let details = """
        { "current_version": { "file": { "url": "https://evil.example/f.xpi" } } }
        """
        XCTAssertThrowsError(try TotusFirefoxAddonFile(details: Data(details.utf8))) { error in
            XCTAssertEqual(error as? TotusFirefoxAddonFile.Error, .notFromFirefoxAddons)
        }
        let plain = """
        { "current_version": { "file": { "url": "http://addons.mozilla.org/f.xpi" } } }
        """
        XCTAssertThrowsError(try TotusFirefoxAddonFile(details: Data(plain.utf8))) { error in
            XCTAssertEqual(error as? TotusFirefoxAddonFile.Error, .notFromFirefoxAddons)
        }
    }

    func testFirefoxAddonFile_refusesUnreadableDetails() {
        for details in ["", "{}", "{ \"current_version\": { \"files\": [] } }", "<html>"] {
            XCTAssertThrowsError(try TotusFirefoxAddonFile(details: Data(details.utf8))) { error in
                XCTAssertEqual(error as? TotusFirefoxAddonFile.Error, .unreadable, details)
            }
        }
    }
}
