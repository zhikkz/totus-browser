// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared

/// Totus features that can be turned off as a whole. They do not go through Nimbus, which Totus replaces with
/// its built-in defaults.
enum TotusFeature: String, CaseIterable, Sendable {
    case developerTools
    /// The profiles page in Settings. Turned off, it is hidden, but tabs of existing profiles keep their data
    /// and proxy.
    case profiles
    /// Fingerprint settings in profiles: time zone, location and opt-in noise (D41). Turned off, no page gets a
    /// fingerprint, the settings are hidden and new profiles get none, but profiles keep theirs.
    case fingerprint
    /// Calendar files (`.ics`) a page offers are downloaded through the tab's profile and their events added with
    /// the system's event editor (D19). Turned off, they go to Safari as upstream does, which a profile with a proxy
    /// refuses.
    case calendarFiles
    /// Pages report the videos they play to the app, which keeps them for each page load and offers none on a page
    /// that uses DRM (M6), and lists them for download (M7). Turned off, pages report nothing and the page button
    /// shows no videos; video download tasks already added still run.
    case mediaSniffing
    /// Installed extensions run in the profiles they are enabled in, and can be installed and managed (M5). Turned
    /// off, none runs, and the store button and Settings > Extensions are hidden; what is installed stays.
    case webExtensions

    var isEnabledByDefault: Bool {
        switch self {
        case .developerTools, .profiles, .calendarFiles, .fingerprint, .webExtensions, .mediaSniffing: return true
        }
    }
}

/// Reads whether a Totus feature is on. A value stored under `key(for:)` overrides the default; without prefs,
/// every feature has its default.
struct TotusFeatureFlags {
    static let keyPrefix = "totus.feature."

    let prefs: Prefs?

    static func key(for feature: TotusFeature) -> String {
        keyPrefix + feature.rawValue
    }

    func isEnabled(_ feature: TotusFeature) -> Bool {
        prefs?.boolForKey(Self.key(for: feature)) ?? feature.isEnabledByDefault
    }
}
