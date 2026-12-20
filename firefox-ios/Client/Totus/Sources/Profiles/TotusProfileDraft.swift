// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// A profile as its editor shows it, before it is saved.
struct TotusProfileDraft: Equatable, Identifiable {
    enum Problem: Equatable {
        case missingName
        case invalidLocation
    }

    /// The profile's ID, or the ID a new profile gets.
    let id: UUID
    var name: String
    var color: TotusProfileColor
    var note: String
    var warnsOfFraudulentWebsites: Bool
    var sharesBookmarks: Bool
    var fingerprint: TotusFingerprintSettings?
    var webRTC: TotusWebRTCMode
    let original: TotusProfile?

    /// A new profile gets `newFingerprint`.
    init(profile: TotusProfile?,
         newColor: TotusProfileColor = .blue,
         newFingerprint: TotusFingerprintSettings? = nil) {
        id = profile?.id ?? UUID()
        name = profile?.name ?? ""
        color = profile?.color ?? newColor
        note = profile?.note ?? ""
        warnsOfFraudulentWebsites = profile?.warnsOfFraudulentWebsites ?? true
        sharesBookmarks = profile?.sharesBookmarks ?? false
        fingerprint = profile == nil ? newFingerprint : profile?.fingerprint
        webRTC = profile?.webRTC ?? .allowed
        original = profile
    }

    var isNew: Bool { original == nil }
    var isDefault: Bool { id == TotusProfile.defaultID }
    var usesFingerprint: Bool { fingerprint?.isEnabled == true }

    /// Turns the fingerprint on or off. A profile that never had one gets `new` the first time; one that had keeps its
    /// seed and time zone, so turning it back on gives its pages the same values as before.
    mutating func setUsesFingerprint(_ isOn: Bool, new: TotusFingerprintSettings) {
        if fingerprint == nil {
            guard isOn else { return }
            fingerprint = new
        }
        fingerprint?.isEnabled = isOn
    }

    /// Gives the fingerprint another seed, so pages read other canvas, WebGL and audio noise.
    mutating func renewNoise<Generator: RandomNumberGenerator>(using generator: inout Generator) {
        fingerprint = fingerprint?.reseeded(using: &generator)
    }

    mutating func renewNoise() {
        var generator = SystemRandomNumberGenerator()
        renewNoise(using: &generator)
    }

    var problems: [Problem] {
        var problems: [Problem] = []
        if !isDefault, trimmedName.isEmpty {
            problems.append(.missingName)
        }
        if usesFingerprint, fingerprint?.geolocation.isValid == false {
            problems.append(.invalidLocation)
        }
        return problems
    }

    var isValid: Bool { problems.isEmpty }

    /// The profile to save. A new profile is created at `createdAt`.
    func profile(createdAt: Date = Date()) -> TotusProfile {
        TotusProfile(id: id,
                     name: trimmedName,
                     color: color,
                     note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                     warnsOfFraudulentWebsites: warnsOfFraudulentWebsites,
                     sharesBookmarks: !isDefault && sharesBookmarks,
                     fingerprint: fingerprint,
                     webRTC: webRTC,
                     createdAt: original?.createdAt ?? createdAt)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
