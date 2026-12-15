// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import WebKit

/// Web views outside the tabs (help and settings pages, the privacy policy, terms of use): they keep nothing, and
/// go through the proxy of their window's profile. A profile without a proxy set up gets one that cannot connect,
/// so they fail rather than connect directly. Their pages never need WebRTC or WebTransport, which would connect
/// directly.
enum TotusAuxiliaryWebView {
    @MainActor
    static func prepare(_ configuration: WKWebViewConfiguration,
                        forWindow window: WindowUUID?,
                        routes: TotusProxyRoutes = .shared) {
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = routes.configurations(forProfile: routes.profileID(inWindow: window))
        configuration.websiteDataStore = store
        TotusWebKitSwitch.webRTC.setEnabled(false, in: configuration.preferences)
        TotusWebKitSwitch.webTransport.setEnabled(false, in: configuration.preferences)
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

    /// What a link would have handed to Safari.
    enum SafariHandoff {
        case calendar
        case configurationProfile
    }

    @MainActor
    static func safariBypassesProxyAlert(for handoff: SafariHandoff) -> UIAlertController {
        let message = switch handoff {
        case .calendar: TotusStrings.Profiles.safariBypassMessage
        case .configurationProfile: TotusStrings.Profiles.safariBypassConfigurationProfileMessage
        }
        let alert = UIAlertController(title: TotusStrings.Profiles.safariBypassTitle,
                                      message: message,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Profiles.ok, style: .default))
        return alert
    }
}
