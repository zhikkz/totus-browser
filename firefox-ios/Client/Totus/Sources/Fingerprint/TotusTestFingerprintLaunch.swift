// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared

/// What the fingerprint site checks start with, with `LaunchArguments.TotusTestFingerprintPrefix` and a time zone:
/// the fingerprint feature on, and a profile named Fingerprint whose fingerprint has a fixed seed and that time zone.
/// Only the UI test app delegate reads it.
enum TotusTestFingerprintLaunch {
    static let profileID = UUID(uuidString: "5E7A0C1D-3B42-4F6E-9A15-7C2D8B9E0F21")!
    static let seed: UInt32 = 20_261_215

    static func profile(timeZone: String) -> TotusProfile {
        TotusProfile(id: profileID,
                     name: "Fingerprint",
                     color: .purple,
                     fingerprint: TotusFingerprintSettings(templateID: TotusDeviceTemplate.thisDeviceID,
                                                           seed: seed,
                                                           timeZone: timeZone))
    }

    /// Turns the feature on and adds or replaces the profile, when `arguments` ask for it. Call it before the profile
    /// list is read. Returns whether they asked.
    @discardableResult
    static func apply(arguments: [String], store: TotusProfileStoring, prefs: Prefs) throws -> Bool {
        let prefix = LaunchArguments.TotusTestFingerprintPrefix
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return false }
        let timeZone = String(argument.dropFirst(prefix.count))
        guard TimeZone(identifier: timeZone) != nil else { throw TotusTestFingerprintLaunchError.unknownTimeZone }
        prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
        var list = try store.load()
        list.save(profile(timeZone: timeZone))
        try store.save(list)
        return true
    }
}

enum TotusTestFingerprintLaunchError: Error, Equatable {
    case unknownTimeZone
}
