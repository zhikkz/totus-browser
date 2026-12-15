// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebEngine
import Shared
import WebKit
#if TOTUS
// TOTUS: for the site images of private tabs.
import SiteImageView
#endif

@MainActor
class TabConfigurationProvider {
    // A WKWebViewConfiguration used for normal tabs
    var configuration: WKEngineConfiguration {
        configuration(from: profile, isPrivate: false)
    }

    // A WKWebViewConfiguration used for private mode tabs
    var privateConfiguration: WKEngineConfiguration {
        configuration(from: profile, isPrivate: true)
    }

    private let configurationProvider = DefaultWKEngineConfigurationProvider()
    private let profile: Profile
    private weak let tabManager: TabManager?

    init(profile: Profile, tabManager: TabManager) {
        self.profile = profile
        self.tabManager = tabManager
    }

    func configuration(isPrivate: Bool) -> WKEngineConfiguration {
        if isPrivate {
            privateConfiguration
        } else {
            configuration
        }
    }

    func updateAllowsPopups(_ allowsPopups: Bool) {
        configuration.webViewConfiguration.preferences.javaScriptCanOpenWindowsAutomatically = allowsPopups
        privateConfiguration.webViewConfiguration.preferences.javaScriptCanOpenWindowsAutomatically = allowsPopups
    }

    func updateMediaTypesRequiringUserActionForPlayback(_ mediaType: WKAudiovisualMediaTypes) {
        configuration.webViewConfiguration.mediaTypesRequiringUserActionForPlayback = mediaType
        privateConfiguration.webViewConfiguration.mediaTypesRequiringUserActionForPlayback = mediaType
    }

    func endPrivateBrowsingSession() {
        configurationProvider.endPrivateBrowsingSession()
#if TOTUS
        TotusWebsiteDataStores.shared.endPrivateBrowsing()
        TotusSiteImageStores.shared.endPrivateBrowsing()
        TotusRequestCaches.shared.endPrivateBrowsing()
#endif
    }

#if TOTUS
    // TOTUS: each profile has its own website data and proxy, in a store for normal and one for private tabs, and
    // its own fraudulent website warning setting.
    func configuration(for tab: Tab, profiles: TotusProfileManager = .shared) -> WKEngineConfiguration {
        let engineConfiguration = configuration(isPrivate: tab.isPrivate)
        engineConfiguration.webViewConfiguration.websiteDataStore =
            TotusWebsiteDataStores.shared.store(forProfile: tab.profileID, isPrivate: tab.isPrivate)
        engineConfiguration.webViewConfiguration.preferences.isFraudulentWebsiteWarningEnabled =
            profiles.warnsOfFraudulentWebsites(inProfile: tab.profileID)
        return engineConfiguration
    }
#endif

    private func configuration(from profile: Profile, isPrivate: Bool) -> WKEngineConfiguration {
        let blockPopups = profile.prefs.boolForKey(PrefsKeys.KeyBlockPopups) ?? true
        let autoPlay = AutoplayAccessors.getMediaTypesRequiringUserActionForPlayback(profile.prefs)
        let parameters = WKWebViewParameters(
            blockPopups: blockPopups,
            isPrivate: isPrivate,
            autoPlay: autoPlay,
            schemeHandler: InternalSchemeHandler()
        )
        let engineConfiguration = configurationProvider.createConfiguration(parameters: parameters)

        // Register the reader mode scheme handler alongside the `internal://` one
        if ReaderModeSchemeHandler.isCustomSchemeEnabled {
            let webViewConfig = engineConfiguration.webViewConfiguration
            if webViewConfig.urlSchemeHandler(forURLScheme: ReaderModeSchemeHandler.scheme) == nil {
                webViewConfig.setURLSchemeHandler(
                    ReaderModeSchemeHandler(profile: profile, tabManager: tabManager ?? nil),
                    forURLScheme: ReaderModeSchemeHandler.scheme
                )
            }
        }
        return engineConfiguration
    }
}
