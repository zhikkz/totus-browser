// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import TestKit
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusNavigationLogTests: XCTestCase {
    func testRecord_logsTheStepAndTheWebViewAtDebugLevel() {
        let logger = MockLogger()
        let webView = WKWebView()

        TotusNavigationLog.record("committed", in: webView, logger: logger)

        XCTAssertEqual(logger.savedMessage,
                       "Page load in web view \(TotusNavigationLog.name(of: webView)): committed")
        XCTAssertEqual(logger.savedLevel, .debug)
        XCTAssertEqual(logger.savedCategory, .webview)
    }

    func testName_tellsWebViewsApart() {
        let first = WKWebView()
        let second = WKWebView()

        XCTAssertEqual(TotusNavigationLog.name(of: first), TotusNavigationLog.name(of: first))
        XCTAssertNotEqual(TotusNavigationLog.name(of: first), TotusNavigationLog.name(of: second))
    }
}
