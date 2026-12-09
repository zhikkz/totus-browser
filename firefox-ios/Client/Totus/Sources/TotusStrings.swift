// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Text for Totus features, from `Totus.strings` in `Totus/Resources`. English and Simplified Chinese are kept
/// complete; other languages fall back to the English value given here.
enum TotusStrings {
    static let table = "Totus"

    enum Settings {
        /// Takes the upstream version, such as 163.0.
        static let upstreamVersion = NSLocalizedString(
            "Settings.Version.Upstream",
            tableName: TotusStrings.table,
            value: "upstream %@",
            comment: "Settings > About: the upstream version Totus is built from, after the app version.")
    }
}
