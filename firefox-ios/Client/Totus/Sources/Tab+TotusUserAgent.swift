// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import WebKit

extension Tab {
    /// The `customUserAgent` for a page at `url`: Safari's desktop User-Agent when the tab shows the desktop site,
    /// nil (WebKit's own mobile User-Agent) otherwise.
    static func totusCustomUserAgent(for url: URL?, isPrivate: Bool, isPad: Bool) -> String? {
        let changedUserAgent = url.map { ChangeUserAgent.contains(url: $0, isPrivate: isPrivate) } ?? false
        let desktop = TotusUserAgent.wantsDesktop(changedUserAgent: changedUserAgent, isPad: isPad)
        return desktop ? UserAgent.desktopUserAgent() : nil
    }

    /// Sets the web view's User-Agent for a page at `url` before its request starts. The navigation delegate sets it
    /// again, but a new web view sends its first request with the User-Agent it had before that, so without this the
    /// first page on an iPad would get a mobile header and a desktop `navigator.userAgent`.
    func totusPrepareUserAgent(of webView: WKWebView, for url: URL?) {
        let webURL = url.flatMap { Self.isWebPage($0) ? $0 : nil }
        // An internal page keeps the User-Agent the web view has, unless the web view is new.
        guard webURL != nil || webView.url == nil else { return }
        webView.customUserAgent = Self.totusCustomUserAgent(for: webURL,
                                                            isPrivate: isPrivate,
                                                            isPad: UIDeviceDetails.userInterfaceIdiom == .pad)
    }

    /// What the app's requests for this tab send: its web view's User-Agent, or, before it has a web view, the one
    /// it will have for its page.
    var totusRequestUserAgent: TotusRequestUserAgent {
        guard let webView else {
            let isPad = UIDeviceDetails.userInterfaceIdiom == .pad
            return .tab(customUserAgent: Self.totusCustomUserAgent(for: url, isPrivate: isPrivate, isPad: isPad))
        }
        return .tab(customUserAgent: webView.customUserAgent)
    }

    private static func isWebPage(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !InternalURL.isValid(url: url)
    }
}
