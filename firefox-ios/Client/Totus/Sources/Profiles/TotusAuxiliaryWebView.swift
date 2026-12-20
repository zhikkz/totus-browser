// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import WebKit

/// Help and settings pages use isolated temporary storage.
enum TotusAuxiliaryWebView {
    @MainActor
    static func prepare(_ configuration: WKWebViewConfiguration,
                        forWindow window: WindowUUID?,
                        routes: TotusProfileRoutes = .shared) {
        let store = WKWebsiteDataStore.nonPersistent()
        if !routes.isAvailable(routes.profileID(inWindow: window)) {
            store.proxyConfigurations = [TotusProfileRoutes.unreachable]
        }
        configuration.websiteDataStore = store
        TotusWebKitSwitch.webRTC.setEnabled(false, in: configuration.preferences)
        TotusWebKitSwitch.webTransport.setEnabled(false, in: configuration.preferences)
    }
}
