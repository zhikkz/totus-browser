// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Builds the script that gives a profile's pages its fingerprint settings from `TotusFingerprint.js`.
struct TotusFingerprintScript {
    enum BuildError: Error, Equatable {
        case missingPlaceholder(String)
    }

    /// What the script reads; see `CONFIG` in `TotusFingerprint.js`. A value left out keeps the real one.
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
        var hardwareConcurrency: Int?
        var languages: [String]
        var timeZone: String?
        var webGLVendor: String?
        var webGLRenderer: String?
        var geolocation: Geolocation?

        init(settings: TotusFingerprintSettings, token: String) {
            self.token = token
            seed = settings.seed
            hardwareConcurrency = TotusDeviceTemplate.template(withID: settings.templateID)?.hardwareConcurrency
            languages = settings.languages.filter(Self.isLanguageTag)
            timeZone = settings.timeZone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 }
            webGLVendor = settings.webGLVendor.flatMap { $0.isEmpty ? nil : $0 }
            webGLRenderer = settings.webGLRenderer.flatMap { $0.isEmpty ? nil : $0 }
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

        static func isLanguageTag(_ tag: String) -> Bool {
            tag.range(of: "^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$", options: .regularExpression) != nil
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
