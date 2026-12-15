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

    var isEnabledByDefault: Bool {
        switch self {
        case .developerTools, .profiles: return true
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
