// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The time zones a profile's fingerprint can give its pages, as its editor lists them.
enum TotusTimeZoneChoices {
    /// The time zones whose identifier, city or name in `locale` contains `query`, sorted by identifier. All of them for
    /// an empty query.
    static func identifiers(matching query: String,
                            in identifiers: [String] = TimeZone.knownTimeZoneIdentifiers,
                            locale: Locale = .current) -> [String] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let known = identifiers.filter { TimeZone(identifier: $0) != nil }.sorted()
        guard !query.isEmpty else { return known }
        return known.filter { identifier in
            [identifier, city(of: identifier), name(of: identifier, locale: locale) ?? ""].contains {
                $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// The last part of the identifier, with spaces: `New York` for `America/New_York`.
    static func city(of identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }

    /// The zone's generic name in `locale`, such as `Eastern Time`.
    static func name(of identifier: String, locale: Locale = .current) -> String? {
        TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: locale)
    }

    /// The zone's offset from UTC at `date`: `UTC+9`, `UTC+5:45`, `UTC−3:30` or `UTC`.
    static func offset(of identifier: String, at date: Date = Date()) -> String {
        guard let seconds = TimeZone(identifier: identifier)?.secondsFromGMT(for: date), seconds != 0 else {
            return "UTC"
        }
        let minutes = abs(seconds) / 60
        let hours = "\(seconds < 0 ? "−" : "+")\(minutes / 60)"
        return minutes % 60 == 0 ? "UTC\(hours)" : String(format: "UTC%@:%02d", hours, minutes % 60)
    }
}
