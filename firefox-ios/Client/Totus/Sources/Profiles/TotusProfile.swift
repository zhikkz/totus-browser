// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// A browsing profile: its own cookies and site data, and history. The default profile is the data the app
/// had before profiles existed: `WKWebsiteDataStore.default()` and the original places.db.
struct TotusProfile: Codable, Equatable, Identifiable, Sendable {
    static let defaultID = TotusProfileRoutes.defaultProfileID
    /// The ID of no profile. Requests made for it cannot connect.
    static let unknownID = UUID(uuid: (255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255))

    let id: UUID
    /// Empty for the default profile until the user names it; it then shows a localized name.
    var name: String
    var color: TotusProfileColor
    var note: String
    /// Whether the profile's pages warn before opening a site WebKit's safe browsing lists as fraudulent.
    var warnsOfFraudulentWebsites: Bool
    /// Whether a profile other than the default uses the default profile's bookmarks, pinned sites and reading
    /// list rather than its own. Its own stay in its directory while it shares, and show again when it stops.
    var sharesBookmarks: Bool
    /// Nil until the user first turns fingerprinting on for a profile that never had it: its pages read the real
    /// values.
    var fingerprint: TotusFingerprintSettings?
    var webRTC: TotusWebRTCMode
    let createdAt: Date

    var isDefault: Bool { id == Self.defaultID }

    /// Whether the profile's pages read the template's values and noisy canvas, WebGL and audio data.
    /// The default profile's pages always read the real values.
    var usesFingerprint: Bool { !isDefault && fingerprint?.isEnabled == true }

    var blocksWebRTC: Bool { webRTC == .off }

    /// What tabs store as their profile: nil for the default profile, so tabs saved before profiles existed
    /// belong to it.
    var tabProfileID: UUID? { isDefault ? nil : id }

    /// The default profile as it is before the user changes it. It holds data from before profiles existed, so it
    /// has no real creation date.
    static func makeDefault() -> TotusProfile {
        TotusProfile(id: defaultID, name: "", color: .gray, note: "", createdAt: Date(timeIntervalSince1970: 0))
    }

    init(id: UUID = UUID(),
         name: String,
         color: TotusProfileColor,
         note: String = "",
         warnsOfFraudulentWebsites: Bool = true,
         sharesBookmarks: Bool = false,
         fingerprint: TotusFingerprintSettings? = nil,
         webRTC: TotusWebRTCMode = .allowed,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.color = color
        self.note = note
        self.warnsOfFraudulentWebsites = warnsOfFraudulentWebsites
        self.sharesBookmarks = sharesBookmarks
        self.fingerprint = fingerprint
        self.webRTC = webRTC
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = (try? container.decodeIfPresent(TotusProfileColor.self, forKey: .color)) ?? .gray
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        warnsOfFraudulentWebsites = try container.decodeIfPresent(Bool.self, forKey: .warnsOfFraudulentWebsites) ?? true
        sharesBookmarks = try container.decodeIfPresent(Bool.self, forKey: .sharesBookmarks) ?? false
        fingerprint = try container.decodeIfPresent(TotusFingerprintSettings.self, forKey: .fingerprint)
        webRTC = (try? container.decodeIfPresent(TotusWebRTCMode.self, forKey: .webRTC)) ?? .allowed
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
    }

    /// A new profile with this one's settings, but none of its data: with its own bookmarks it starts
    /// with none. A copy of the default profile shares no bookmarks, as the default profile has its own. The copy's
    /// fingerprint has another seed, so pages cannot tell the two apart by their canvas, WebGL or audio data.
    func duplicate<Generator: RandomNumberGenerator>(named name: String,
                                                     id: UUID = UUID(),
                                                     createdAt: Date = Date(),
                                                     using generator: inout Generator) -> TotusProfile {
        TotusProfile(id: id,
                     name: name,
                     color: color,
                     note: note,
                     warnsOfFraudulentWebsites: warnsOfFraudulentWebsites,
                     sharesBookmarks: !isDefault && sharesBookmarks,
                     fingerprint: fingerprint?.reseeded(using: &generator),
                     webRTC: webRTC,
                     createdAt: createdAt)
    }

    func duplicate(named name: String, id: UUID = UUID(), createdAt: Date = Date()) -> TotusProfile {
        var generator = SystemRandomNumberGenerator()
        return duplicate(named: name, id: id, createdAt: createdAt, using: &generator)
    }
}

enum TotusProfileColor: String, Codable, CaseIterable, Sendable {
    case blue, green, orange, red, purple, pink, teal, yellow, gray
}

/// The file listing the profiles. The default profile is always the first entry.
struct TotusProfileList: Codable, Equatable, Sendable {
    /// 3 removes saved network overrides.
    static let currentVersion = 3

    var version: Int
    var needsNetworkConsent = false
    private(set) var profiles: [TotusProfile]

    init(profiles: [TotusProfile]) {
        self.version = Self.currentVersion
        self.profiles = Self.withDefaultFirst(profiles)
    }

    /// Reads a list in the current format: `TotusProfileFileStore` brings older ones up to date first.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        needsNetworkConsent = try container.decodeIfPresent(Bool.self, forKey: .needsNetworkConsent) ?? false
        let saved = try container.decode([TotusProfile].self, forKey: .profiles)
        guard saved.contains(where: \.isDefault),
              Set(saved.map(\.id)).count == saved.count else { throw CocoaError(.fileReadCorruptFile) }
        profiles = Self.withDefaultFirst(saved)
    }

    static let initial = TotusProfileList(profiles: [])

    var defaultProfile: TotusProfile {
        profiles[0]
    }

    func profile(withID id: UUID) -> TotusProfile? {
        profiles.first { $0.id == id }
    }

    /// The profile a tab belongs to. A tab of a deleted profile has none.
    func profile(forTab tabProfileID: UUID?) -> TotusProfile? {
        profile(withID: tabProfileID ?? TotusProfile.defaultID)
    }

    /// Adds `profile`, or replaces the one with its ID.
    mutating func save(_ profile: TotusProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }

    /// Removes the profile with `id`. The default profile cannot be removed.
    @discardableResult
    mutating func remove(_ id: UUID) -> TotusProfile? {
        guard id != TotusProfile.defaultID, let index = profiles.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return profiles.remove(at: index)
    }

    private static func withDefaultFirst(_ profiles: [TotusProfile]) -> [TotusProfile] {
        var seen = Set<UUID>()
        let unique = profiles.filter { seen.insert($0.id).inserted }
        let defaultProfile = unique.first(where: \.isDefault) ?? .makeDefault()
        return [defaultProfile] + unique.filter { !$0.isDefault }
    }
}
