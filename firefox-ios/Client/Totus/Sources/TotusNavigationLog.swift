// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import WebKit

/// Debug lines in the app's own log for the steps of each page load, so a load that stalls can be traced to the step
/// it stalls at. A line names the web view, never the page.
@MainActor
enum TotusNavigationLog {
    static func record(_ step: String, in webView: WKWebView, logger: Logger) {
        logger.log("Page load in web view \(name(of: webView)): \(step)", level: .debug, category: .webview)
    }

    /// A name that tells the app's web views apart while they exist.
    static func name(of webView: WKWebView) -> String {
        return String(UInt(bitPattern: ObjectIdentifier(webView).hashValue), radix: 16)
    }
}
