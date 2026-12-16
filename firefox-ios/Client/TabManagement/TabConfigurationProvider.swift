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
#if TOTUS
        // TOTUS: each profile's tabs have their own preferences.
        TotusWebPreferences.shared.forEach { $0.javaScriptCanOpenWindowsAutomatically = allowsPopups }
#endif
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
        TotusMediaDownloads.shared.endPrivateBrowsing()
#endif
    }

#if TOTUS
    // TOTUS: each profile has its own website data and proxy, in a store for normal and one for private tabs, and
    // its own preferences: the fraudulent website warning and WebRTC. WebKit shares a configuration's preferences
    // with every web view made from it, so the tab gets a copy of the configuration with its profile's preferences,
    // and the configuration every tab starts from keeps its own. A profile with a time zone gets the process pool
    // of that time zone, and a profile with extensions their controller.
    func configuration(for tab: Tab,
                       profiles: TotusProfileManager = .shared,
                       preferences: TotusWebPreferences = .shared,
                       fingerprint: TotusFingerprint = .shared,
                       timeZonePools: TotusTimeZonePools = .shared,
                       extensions: TotusExtensionRuntime = .shared) -> WKEngineConfiguration {
        var engineConfiguration = configuration(isPrivate: tab.isPrivate)
        let shared = engineConfiguration.webViewConfiguration
        let base = shared.preferences
        let webViewConfiguration = shared.copy() as? WKWebViewConfiguration ?? shared
        let policy = profiles.pagePolicy(inProfile: tab.profileID)
        webViewConfiguration.websiteDataStore =
            TotusWebsiteDataStores.shared.store(forProfile: tab.profileID, isPrivate: tab.isPrivate)
        webViewConfiguration.preferences = preferences.preferences(forProfile: tab.profileID,
                                                                   policy: policy,
                                                                   base: base)
        if let timeZone = fingerprint.timeZone(for: policy) {
            timeZonePools.apply(timeZone: timeZone, to: webViewConfiguration)
        }
        webViewConfiguration.webExtensionController = extensions.controller(forProfile: tab.totusProfileKey)
        engineConfiguration.webViewConfiguration = webViewConfiguration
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
