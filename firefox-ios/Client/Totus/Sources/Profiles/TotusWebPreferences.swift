// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import UIKit
import WebKit

/// What WebKit lets a profile's pages do, which of upstream's guards against requests that bypass a proxy they get,
/// and what they read about the device.
struct TotusPagePolicy: Equatable, Sendable {
    /// For a profile the list does not name: nothing connects for it, and its pages get every guard.
    static let unknownProfile = TotusPagePolicy(warnsOfFraudulentWebsites: true, allowsWebRTC: false, usesProxy: true)

    var warnsOfFraudulentWebsites: Bool
    /// Never with a proxy: WebKit sends WebRTC's traffic straight from the device, around the proxy.
    let allowsWebRTC: Bool
    /// Whether the pages connect through a proxy: they then get upstream's rule that blocks DNS prefetching,
    /// which before iOS 27.2 looks hosts up outside the proxy.
    let usesProxy: Bool
    /// Nil when the pages read the real values.
    var fingerprint: TotusFingerprintSettings?

    init(warnsOfFraudulentWebsites: Bool,
         allowsWebRTC: Bool,
         usesProxy: Bool,
         fingerprint: TotusFingerprintSettings? = nil) {
        self.warnsOfFraudulentWebsites = warnsOfFraudulentWebsites
        self.allowsWebRTC = allowsWebRTC && !usesProxy
        self.usesProxy = usesProxy
        self.fingerprint = fingerprint
    }

    init(_ profile: TotusProfile) {
        self.init(warnsOfFraudulentWebsites: profile.warnsOfFraudulentWebsites,
                  allowsWebRTC: !profile.blocksWebRTC,
                  usesProxy: profile.proxy != nil,
                  fingerprint: profile.usesFingerprint ? profile.fingerprint : nil)
    }

    /// WebTransport runs over QUIC, which an HTTP CONNECT or SOCKS5 proxy does not carry, so it is off with a proxy.
    var allowsWebTransport: Bool { !usesProxy }

    /// Whether the pages get upstream's leak guard script, which blocks cross-site WebAuthn requests WebKit makes
    /// outside the proxy.
    var runsLeakGuardScript: Bool { usesProxy }

    /// The switches this policy needs off that are not off in `preferences`, because WebKit has no way to turn them
    /// off. Pages must not load with any: they could connect around the proxy.
    @MainActor
    func switchesLeftOn(in preferences: WKPreferences) -> [TotusWebKitSwitch] {
        var left: [TotusWebKitSwitch] = []
        if !allowsWebRTC, TotusWebKitSwitch.webRTC.isEnabled(in: preferences) != false {
            left.append(.webRTC)
        }
        if !allowsWebTransport, TotusWebKitSwitch.webTransport.isEnabled(in: preferences) != false {
            left.append(.webTransport)
        }
        return left
    }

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
        apply(.webRTC, enabled: policy.allowsWebRTC, to: profilePreferences)
        apply(.webTransport, enabled: policy.allowsWebTransport, to: profilePreferences)
        return profilePreferences
    }

    /// New preferences for a profile's extension pages, with `policy` applied. They are not kept: a change of policy
    /// drops the profile's extension controller, and the next one gets new preferences.
    func extensionPagePreferences(policy: TotusPagePolicy) -> WKPreferences {
        let extensionPreferences = WKPreferences()
        extensionPreferences.isFraudulentWebsiteWarningEnabled = policy.warnsOfFraudulentWebsites
        apply(.webRTC, enabled: policy.allowsWebRTC, to: extensionPreferences)
        apply(.webTransport, enabled: policy.allowsWebTransport, to: extensionPreferences)
        return extensionPreferences
    }

    /// Makes a change every profile shares, such as whether pages may open windows by themselves.
    func forEach(_ change: (WKPreferences) -> Void) {
        preferences.values.forEach(change)
    }

    private func apply(_ webKitSwitch: TotusWebKitSwitch, enabled: Bool, to preferences: WKPreferences) {
        guard webKitSwitch.isEnabled(in: preferences) != enabled,
              !webKitSwitch.setEnabled(enabled, in: preferences) else { return }
        logger.log("Could not turn \(webKitSwitch.name) \(enabled ? "on" : "off"): WebKit has no switch for it.",
                   level: .fatal,
                   category: .webview)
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

/// A WebKit setting with no public API: a private property of `WKPreferences`, or one of WebKit's features. Off,
/// no frame of a page has the API, including frames no user script runs in.
struct TotusWebKitSwitch: Equatable, Sendable {
    enum Access: Equatable {
        case property(getter: String, setter: String)
        case feature(key: String)
    }

    /// `RTCPeerConnection` and the rest of WebRTC.
    static let webRTC = TotusWebKitSwitch(name: "WebRTC",
                                          access: .property(getter: "_peerConnectionEnabled",
                                                            setter: "_setPeerConnectionEnabled:"))
    static let webTransport = TotusWebKitSwitch(name: "WebTransport", access: .feature(key: "WebTransportEnabled"))

    private typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
    private typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
    private typealias FeatureGetter = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
    private typealias FeatureSetter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
    private static let featureGetter = NSSelectorFromString("_isEnabledForFeature:")
    private static let featureSetter = NSSelectorFromString("_setEnabled:forFeature:")
    @MainActor private static var features: [String: NSObject] = [:]

    /// What the user reads.
    let name: String
    let access: Access

    /// Whether this WebKit has the switch.
    @MainActor
    var exists: Bool {
        switch access {
        case let .property(getter, setter):
            let preferences = WKPreferences()
            return preferences.responds(to: NSSelectorFromString(getter))
                && preferences.responds(to: NSSelectorFromString(setter))
        case let .feature(key):
            return Self.feature(withKey: key) != nil && WKPreferences().responds(to: Self.featureSetter)
        }
    }

    /// Nil when WebKit has no way to tell.
    @MainActor
    func isEnabled(in preferences: WKPreferences) -> Bool? {
        switch access {
        case let .property(getterName, _):
            let getter = NSSelectorFromString(getterName)
            guard preferences.responds(to: getter) else { return nil }
            return unsafeBitCast(preferences.method(for: getter), to: Getter.self)(preferences, getter)
        case let .feature(key):
            guard let feature = Self.feature(withKey: key), preferences.responds(to: Self.featureGetter) else {
                return nil
            }
            return unsafeBitCast(preferences.method(for: Self.featureGetter), to: FeatureGetter.self)(
                preferences, Self.featureGetter, feature
            )
        }
    }

    /// Whether WebKit took the change.
    @MainActor
    @discardableResult
    func setEnabled(_ enabled: Bool, in preferences: WKPreferences) -> Bool {
        switch access {
        case let .property(_, setterName):
            let setter = NSSelectorFromString(setterName)
            guard preferences.responds(to: setter) else { return false }
            unsafeBitCast(preferences.method(for: setter), to: Setter.self)(preferences, setter, enabled)
        case let .feature(key):
            guard let feature = Self.feature(withKey: key), preferences.responds(to: Self.featureSetter) else {
                return false
            }
            unsafeBitCast(preferences.method(for: Self.featureSetter), to: FeatureSetter.self)(
                preferences, Self.featureSetter, enabled, feature
            )
        }
        return isEnabled(in: preferences) == enabled
    }

    @MainActor
    private static func feature(withKey key: String) -> NSObject? {
        if let feature = features[key] { return feature }
        let selector = NSSelectorFromString("_features")
        guard (WKPreferences.self as AnyObject).responds(to: selector),
              let all = (WKPreferences.self as AnyObject).value(forKey: "_features") as? [NSObject],
              let feature = all.first(where: { $0.value(forKey: "key") as? String == key }) else { return nil }
        features[key] = feature
        return feature
    }
}

/// A page load refused because WebKit cannot do what the page's profile needs: turn off a switch its proxy needs
/// off, or give the pages the profile's time zone, which they would otherwise read as the device's.
@MainActor
struct TotusPageRefusal {
    enum Reason: Equatable {
        case switchesLeftOn([TotusWebKitSwitch])
        case timeZoneNotSet(String)
    }

    let reason: Reason

    /// Nil when the page may load: internal pages and blank documents always may, as they connect nowhere.
    init?(webView: WKWebView,
          url: URL?,
          policy: TotusPagePolicy? = nil,
          fingerprint: TotusFingerprint = .shared) {
        if let url, InternalURL.isValid(url: url) || url.absoluteString == "about:blank" { return nil }
        let policy = policy ?? TotusPagePolicy.of(webView)
        let configuration = webView.configuration
        let left = policy.switchesLeftOn(in: configuration.preferences)
        if !left.isEmpty {
            reason = .switchesLeftOn(left)
        } else if let timeZone = fingerprint.timeZone(for: policy),
                  TotusTimeZonePools.timeZone(of: configuration) != timeZone {
            reason = .timeZoneNotSet(timeZone)
        } else {
            return nil
        }
    }

    /// Why the page is refused, for the log.
    var logDescription: String {
        switch reason {
        case .switchesLeftOn(let switches):
            "WebKit cannot turn off \(switches.map(\.name).joined(separator: ", ")) in a proxied profile"
        case .timeZoneNotSet(let timeZone):
            "the web view does not have the profile's time zone \(timeZone)"
        }
    }

    var alert: UIAlertController {
        let message = switch reason {
        case .switchesLeftOn(let switches):
            String(format: TotusStrings.Profiles.pagesRefusedMessage,
                   ListFormatter.localizedString(byJoining: switches.map(\.name)))
        case .timeZoneNotSet(let timeZone):
            String(format: TotusStrings.Profiles.timeZoneRefusedMessage, timeZone)
        }
        let alert = UIAlertController(title: TotusStrings.Profiles.pagesRefusedTitle,
                                      message: message,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: TotusStrings.Profiles.ok, style: .default))
        return alert
    }
}

/// A tab waiting for upstream's proxy leak guard rule.
struct TotusWeakContentBlockerTab {
    weak var tab: ContentBlockerTab?
}
