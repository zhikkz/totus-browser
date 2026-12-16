// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// What a profile's pages read about the device instead of the real values. Off, they read the real values.
/// Only what WebKit or the script can keep the same in pages, frames, workers, CSS and request headers is here:
/// the screen, the User-Agent, the language and the WebGL vendor and renderer always stay the real ones.
struct TotusFingerprintSettings: Codable, Equatable, Sendable {
    var isEnabled: Bool
    /// A `TotusDeviceTemplate` ID.
    var templateID: String
    /// Decides the noise added to canvas, WebGL and audio data: the same for every visit of the profile.
    var seed: UInt32
    /// An IANA time zone identifier. Nil keeps the system's.
    var timeZone: String?
    var geolocation: TotusGeolocationSetting
    /// Whether canvas, WebGL and audio data get the seed's noise. Sites can notice it, so new profiles start without.
    var addsNoise: Bool

    init(isEnabled: Bool = true,
         templateID: String,
         seed: UInt32,
         timeZone: String? = nil,
         geolocation: TotusGeolocationSetting = TotusGeolocationSetting(),
         addsNoise: Bool = true) {
        self.isEnabled = isEnabled
        self.templateID = templateID
        self.seed = seed
        self.timeZone = timeZone
        self.geolocation = geolocation
        self.addsNoise = addsNoise
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        templateID = try container.decodeIfPresent(String.self, forKey: .templateID) ?? TotusDeviceTemplate.thisDeviceID
        seed = try container.decodeIfPresent(UInt32.self, forKey: .seed) ?? 0
        timeZone = try container.decodeIfPresent(String.self, forKey: .timeZone)
        geolocation = try container.decodeIfPresent(TotusGeolocationSetting.self, forKey: .geolocation)
            ?? TotusGeolocationSetting()
        // Settings saved before noise had its own switch always added it.
        addsNoise = try container.decodeIfPresent(Bool.self, forKey: .addsNoise) ?? true
    }

    /// Settings for a new profile: a random template of the same family and screen as `device`, a random seed, the
    /// system's time zone, the location asked for, and no noise (D41).
    static func random<Generator: RandomNumberGenerator>(
        for device: TotusDeviceDescription,
        using generator: inout Generator
    ) -> TotusFingerprintSettings {
        let template = TotusDeviceTemplate.matching(device).randomElement(using: &generator)
        return TotusFingerprintSettings(templateID: template?.id ?? TotusDeviceTemplate.thisDeviceID,
                                        seed: UInt32.random(in: .min ... .max, using: &generator),
                                        addsNoise: false)
    }

    /// Whether pages need the fingerprint script: for noise or a location other than the one asked for. The time
    /// zone needs none, WebKit sets it.
    var needsScript: Bool {
        addsNoise || geolocation.mode != .ask
    }

    /// The time zone pages read, if it is one the system knows.
    var validTimeZone: String? {
        timeZone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 }
    }

    static func random(for device: TotusDeviceDescription) -> TotusFingerprintSettings {
        var generator = SystemRandomNumberGenerator()
        return random(for: device, using: &generator)
    }

    /// The same settings with another seed, for a copy of the profile that must not share its fingerprint.
    func reseeded<Generator: RandomNumberGenerator>(using generator: inout Generator) -> TotusFingerprintSettings {
        var copy = self
        repeat {
            copy.seed = UInt32.random(in: .min ... .max, using: &generator)
        } while copy.seed == seed
        return copy
    }
}

/// What the profile's pages get when they ask for the device's location.
struct TotusGeolocationSetting: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable, Sendable {
        /// The system asks the user, as in Safari.
        case ask
        case deny
        case fixed
    }

    var mode: Mode
    var latitude: Double
    var longitude: Double
    /// In meters.
    var accuracy: Double

    init(mode: Mode = .ask, latitude: Double = 0, longitude: Double = 0, accuracy: Double = 50) {
        self.mode = mode
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }

    var isValid: Bool {
        mode != .fixed || ((-90...90).contains(latitude) && (-180...180).contains(longitude) && accuracy > 0)
    }
}

/// Whether a profile's pages can use WebRTC. WebKit sends WebRTC's traffic straight from the device, never
/// through the profile's proxy, so a page using it can learn the device's real IP address: while the profile has a
/// proxy, WebRTC is off whatever the mode, and the mode applies again once the proxy is removed.
enum TotusWebRTCMode: String, Codable, CaseIterable, Sendable {
    /// On while the profile connects directly.
    case allowed
    case off

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? (value == "alwaysOff" ? .off : .allowed)
    }

    func isOff(withProxy hasProxy: Bool) -> Bool {
        hasProxy || self == .off
    }
}
