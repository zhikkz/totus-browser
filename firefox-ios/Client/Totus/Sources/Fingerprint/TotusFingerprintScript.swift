// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Builds the script that gives a profile's pages its fingerprint settings from `TotusFingerprint.js`.
struct TotusFingerprintScript {
    enum BuildError: Error, Equatable {
        case missingPlaceholder(String)
    }

    /// What the script reads; see `CONFIG` in `TotusFingerprint.js`. The time zone is not in it: WebKit sets it for
    /// the profile's web content processes, see `TotusTimeZonePools`.
    struct Config: Encodable, Hashable {
        struct Geolocation: Encodable, Hashable {
            /// `deny` or `fixed`.
            var mode: String
            var latitude: Double
            var longitude: Double
            var accuracy: Double
        }

        /// What the script answers when a frame asks whether it already has it.
        var token: String
        var seed: UInt32
        /// Whether canvas, WebGL and audio data get noise.
        var noise: Bool
        var geolocation: Geolocation?

        init(settings: TotusFingerprintSettings, token: String) {
            self.token = token
            seed = settings.seed
            noise = settings.addsNoise
            let location = settings.geolocation
            switch location.mode {
            case .ask:
                geolocation = nil
            case .fixed where location.isValid:
                geolocation = Geolocation(mode: "fixed",
                                          latitude: location.latitude,
                                          longitude: location.longitude,
                                          accuracy: location.accuracy)
            case .deny, .fixed:
                // A fixed location that is out of range is refused rather than replaced by the real one.
                geolocation = Geolocation(mode: "deny", latitude: 0, longitude: 0, accuracy: 0)
            }
        }
    }

    static let resource = "TotusFingerprint"
    static let configPlaceholder = "__TOTUS_FINGERPRINT_CONFIG__"

    let template: String

    init(template: String) {
        self.template = template
    }

    /// Reads the script from the bundle; nil if it is missing.
    init?(bundle: Bundle) {
        guard let url = bundle.url(forResource: Self.resource, withExtension: "js"),
              let template = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        self.init(template: template)
    }

    func source(config: Config) throws -> String {
        let parts = template.components(separatedBy: Self.configPlaceholder)
        guard parts.count == 2 else {
            throw BuildError.missingPlaceholder(Self.configPlaceholder)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return parts[0] + String(decoding: try encoder.encode(config), as: UTF8.self) + parts[1]
    }
}
