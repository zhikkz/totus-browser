// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation

public extension AppInfo {
    /// The upstream version Totus is built from: `TotusUpstreamVersion` in Info.plist, which comes from upstream's
    /// `version.xcconfig`. Version comparisons, migrations and feature gates read this, so that Totus's own
    /// `appVersion` (0.1.0) never reads as a very old release.
    static var upstreamVersion: String {
        guard let version = applicationBundle.object(forInfoDictionaryKey: "TotusUpstreamVersion") as? String,
              !version.isEmpty else {
            fatalError("TotusUpstreamVersion not found in info.plist")
        }
        return version
    }
}
#endif
