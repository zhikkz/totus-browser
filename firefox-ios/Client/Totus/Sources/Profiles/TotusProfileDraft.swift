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

    /// Turns the fingerprint on or off. Off, it keeps its time zone and location, so turning it back on gives the
    /// profile's pages the same values as before.
    mutating func setUsesFingerprint(_ isOn: Bool) {
        if isOn, fingerprint == nil {
            fingerprint = TotusFingerprintSettings()
        }
        fingerprint?.isEnabled = isOn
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
