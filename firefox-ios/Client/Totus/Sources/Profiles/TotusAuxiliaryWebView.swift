// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import WebKit

/// Web views outside the tabs (help and settings pages, the privacy policy, terms of use): they keep nothing, and
/// go through the proxy of their window's profile. A profile without a proxy set up gets one that cannot connect,
/// so they fail rather than connect directly.
enum TotusAuxiliaryWebView {
    @MainActor
    static func prepare(_ configuration: WKWebViewConfiguration,
                        forWindow window: WindowUUID?,
                        routes: TotusProxyRoutes = .shared) {
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = routes.configurations(forProfile: routes.profileID(inWindow: window))
        configuration.websiteDataStore = store
    }
}

extension TotusAuxiliaryWebView {
    /// Whether a link of the web view's page may open in Safari (`SFSafariViewController`), which does not use
    /// Totus's proxies: only when the page's profile connects directly.
    @MainActor
    static func mayOpenInSafari(from webView: WKWebView,
                                stores: TotusWebsiteDataStores = .shared,
                                routes: TotusProxyRoutes = .shared) -> Bool {
        let profileID = stores.profileID(of: webView.configuration.websiteDataStore)
        return routes.configurations(forProfile: profileID).isEmpty
    }

    @MainActor
    static func safariBypassesProxyAlert() -> UIAlertController {
        let alert = UIAlertController(title: TotusStrings.Profiles.safariBypassTitle,
                                      message: TotusStrings.Profiles.safariBypassMessage,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Profiles.ok, style: .default))
        return alert
    }
}
