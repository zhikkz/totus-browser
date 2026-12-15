// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// A profile as its editor shows it, before it is saved.
struct TotusProfileDraft: Equatable, Identifiable {
    enum Problem: Equatable {
        case missingName
        case invalidServer
        case passwordWithoutUsername
        case credentialTooLong
        case invalidLocation
    }

    /// SOCKS5 sends each of the username and password with a one-byte length.
    static let maximumCredentialLength = 255

    /// The profile's ID, or the ID a new profile gets.
    let id: UUID
    var name: String
    var color: TotusProfileColor
    var note: String
    var usesProxy: Bool
    var proxyKind: TotusProxySettings.Kind
    var host: String
    var port: String
    var username: String
    var password: String
    var warnsOfFraudulentWebsites: Bool
    var sharesBookmarks: Bool
    var fingerprint: TotusFingerprintSettings?
    var webRTC: TotusWebRTCMode
    let original: TotusProfile?
    private let originalCredential: TotusProxyCredential?

    /// A new profile gets `newFingerprint`.
    init(profile: TotusProfile?,
         credential: TotusProxyCredential?,
         newColor: TotusProfileColor = .blue,
         newFingerprint: TotusFingerprintSettings? = nil) {
        id = profile?.id ?? UUID()
        name = profile?.name ?? ""
        color = profile?.color ?? newColor
        note = profile?.note ?? ""
        usesProxy = profile?.proxy != nil
        proxyKind = profile?.proxy?.kind ?? .http
        host = profile?.proxy?.host ?? ""
        port = profile?.proxy.map { String($0.port) } ?? ""
        username = credential?.username ?? ""
        password = credential?.password ?? ""
        warnsOfFraudulentWebsites = profile?.warnsOfFraudulentWebsites ?? true
        sharesBookmarks = profile?.sharesBookmarks ?? false
        fingerprint = profile == nil ? newFingerprint : profile?.fingerprint
        webRTC = profile?.webRTC ?? .allowed
        original = profile
        originalCredential = credential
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
        guard usesProxy else { return problems }
        if proxy?.isValid != true {
            problems.append(.invalidServer)
        }
        if username.isEmpty, !password.isEmpty {
            problems.append(.passwordWithoutUsername)
        }
        if username.utf8.count > Self.maximumCredentialLength || password.utf8.count > Self.maximumCredentialLength {
            problems.append(.credentialTooLong)
        }
        return problems
    }

    var isValid: Bool { problems.isEmpty }

    /// The proxy the profile gets, or nil when it connects directly or the port is not a number from 1 to 65535.
    var proxy: TotusProxySettings? {
        guard usesProxy,
              let port = UInt16(port.trimmingCharacters(in: .whitespaces)),
              port != 0 else { return nil }
        return TotusProxySettings(kind: proxyKind,
                                  host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                                  port: port,
                                  hasCredential: credential != nil)
    }

    /// What saving does with the proxy's username and password in the keychain.
    var credentialChange: TotusProxyCredentialChange {
        guard let credential else { return originalCredential == nil ? .keep : .remove }
        return credential == originalCredential ? .keep : .set(credential)
    }

    /// The profile to save. A new profile is created at `createdAt`.
    func profile(createdAt: Date = Date()) -> TotusProfile {
        TotusProfile(id: id,
                     name: trimmedName,
                     color: color,
                     note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                     proxy: proxy,
                     warnsOfFraudulentWebsites: warnsOfFraudulentWebsites,
                     sharesBookmarks: !isDefault && sharesBookmarks,
                     fingerprint: fingerprint,
                     webRTC: webRTC,
                     createdAt: original?.createdAt ?? createdAt)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var credential: TotusProxyCredential? {
        guard usesProxy, !username.isEmpty else { return nil }
        return TotusProxyCredential(username: username, password: password)
    }
}
