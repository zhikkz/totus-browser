// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import WebKit

/// What WebKit lets a profile's pages do, and which of upstream's guards against requests that bypass a proxy
/// they get.
struct TotusPagePolicy: Equatable, Sendable {
    /// For a profile the list does not name: nothing connects for it, and its pages get every guard.
    static let unknownProfile = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: false, usesProxy: true)

    var warnsOfFraudulentWebsites: Bool
    var allowsWebRTC: Bool
    /// Whether the pages connect through a proxy: they then get upstream's rule that blocks DNS prefetching,
    /// which before iOS 27.2 looks hosts up outside the proxy.
    var usesProxy: Bool

    init(warnsOfFraudulentWebsites: Bool, allowsWebRTC: Bool, usesProxy: Bool) {
        self.warnsOfFraudulentWebsites = warnsOfFraudulentWebsites
        self.allowsWebRTC = allowsWebRTC
        self.usesProxy = usesProxy
    }

    init(_ profile: TotusProfile) {
        self.init(warnsOfFraudulentWebsites: profile.warnsOfFraudulentWebsites,
                  allowsWebRTC: !profile.blocksWebRTC,
                  usesProxy: profile.proxy != nil)
    }

    /// Whether the pages get upstream's leak guard script, which blocks cross-site WebAuthn requests WebKit makes
    /// outside the proxy. It also hides WebRTC, so a profile that allows WebRTC with a proxy goes without it.
    var runsLeakGuardScript: Bool { usesProxy && !allowsWebRTC }

    /// The policy of the profile whose website data the web view uses; that of an unknown profile for a store no
    /// profile has.
    @MainActor
    static func of(_ webView: WKWebView,
                   stores: TotusWebsiteDataStores = .shared,
                   profiles: TotusProfileManager = .shared) -> TotusPagePolicy {
        profiles.pagePolicy(inProfile: stores.profileID(of: webView.configuration.websiteDataStore))
    }
}

/// The preferences of each profile's web views. WebKit gives every web view made from a configuration the
/// configuration's `WKPreferences`, and applies a change to it to all of them at once, so a setting of one profile
/// made on the shared preferences would reach every tab. Each profile gets its own copy instead.
@MainActor
final class TotusWebPreferences {
    static let shared = TotusWebPreferences()

    private var preferences: [UUID: WKPreferences] = [:]
    private let logger: Logger

    init(logger: Logger = DefaultLogger.shared) {
        self.logger = logger
    }

    /// The profile's preferences with `policy` applied. The first time, they are a copy of `base`, the preferences
    /// every tab starts from.
    func preferences(forProfile profileID: UUID?, policy: TotusPagePolicy, base: WKPreferences) -> WKPreferences {
        let key = profileID ?? TotusProfile.defaultID
        let profilePreferences = preferences[key] ?? makePreferences(from: base)
        preferences[key] = profilePreferences
        if profilePreferences.isFraudulentWebsiteWarningEnabled != policy.warnsOfFraudulentWebsites {
            profilePreferences.isFraudulentWebsiteWarningEnabled = policy.warnsOfFraudulentWebsites
        }
        if TotusWebRTCSwitch.isEnabled(in: profilePreferences) != policy.allowsWebRTC,
           !TotusWebRTCSwitch.setEnabled(policy.allowsWebRTC, in: profilePreferences) {
            logger.log("Could not turn WebRTC \(policy.allowsWebRTC ? "on" : "off"): WebKit has no switch for it.",
                       level: .fatal,
                       category: .webview)
        }
        return profilePreferences
    }

    /// Makes a change every profile shares, such as whether pages may open windows by themselves.
    func forEach(_ change: (WKPreferences) -> Void) {
        preferences.values.forEach(change)
    }

    private func makePreferences(from base: WKPreferences) -> WKPreferences {
        if base.responds(to: #selector(NSCopying.copy(with:))), let copy = base.copy() as? WKPreferences {
            return copy
        }
        logger.log("Could not copy the web view preferences.", level: .warning, category: .webview)
        let preferences = WKPreferences()
        preferences.javaScriptCanOpenWindowsAutomatically = base.javaScriptCanOpenWindowsAutomatically
        return preferences
    }
}

/// WebKit's switch for WebRTC (`RTCPeerConnection`), which is not public. Off, no frame of the page has WebRTC,
/// including frames no user script runs in. It is WebKit's `_peerConnectionEnabled`, or its `PeerConnectionEnabled`
/// feature should that property go.
@MainActor
enum TotusWebRTCSwitch {
    private typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
    private typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
    private typealias FeatureGetter = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
    private typealias FeatureSetter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void

    nonisolated static let getterName = "_peerConnectionEnabled"
    nonisolated static let setterName = "_setPeerConnectionEnabled:"
    nonisolated static let featureKey = "PeerConnectionEnabled"
    private static let featureGetter = NSSelectorFromString("_isEnabledForFeature:")
    private static let featureSetter = NSSelectorFromString("_setEnabled:forFeature:")

    /// Nil when WebKit has no way to tell.
    static func isEnabled(in preferences: WKPreferences,
                          getterName: String = TotusWebRTCSwitch.getterName,
                          featureKey: String = TotusWebRTCSwitch.featureKey) -> Bool? {
        let getter = NSSelectorFromString(getterName)
        if preferences.responds(to: getter) {
            return unsafeBitCast(preferences.method(for: getter), to: Getter.self)(preferences, getter)
        }
        guard let feature = feature(withKey: featureKey), preferences.responds(to: featureGetter) else { return nil }
        return unsafeBitCast(preferences.method(for: featureGetter), to: FeatureGetter.self)(
            preferences, featureGetter, feature
        )
    }

    /// Whether WebKit took the change. The names are WebKit's unless a test passes others.
    @discardableResult
    static func setEnabled(_ enabled: Bool,
                           in preferences: WKPreferences,
                           setterName: String = TotusWebRTCSwitch.setterName,
                           getterName: String = TotusWebRTCSwitch.getterName,
                           featureKey: String = TotusWebRTCSwitch.featureKey) -> Bool {
        let setter = NSSelectorFromString(setterName)
        if preferences.responds(to: setter) {
            unsafeBitCast(preferences.method(for: setter), to: Setter.self)(preferences, setter, enabled)
        } else if let feature = feature(withKey: featureKey), preferences.responds(to: featureSetter) {
            unsafeBitCast(preferences.method(for: featureSetter), to: FeatureSetter.self)(
                preferences, featureSetter, enabled, feature
            )
        } else {
            return false
        }
        return isEnabled(in: preferences, getterName: getterName, featureKey: featureKey) == enabled
    }

    private static func feature(withKey key: String) -> NSObject? {
        let features = NSSelectorFromString("_features")
        guard (WKPreferences.self as AnyObject).responds(to: features) else { return nil }
        let all = (WKPreferences.self as AnyObject).value(forKey: "_features") as? [NSObject]
        return all?.first { $0.value(forKey: "key") as? String == key }
    }
}

/// A tab waiting for upstream's proxy leak guard rule.
struct TotusWeakContentBlockerTab {
    weak var tab: ContentBlockerTab?
}
