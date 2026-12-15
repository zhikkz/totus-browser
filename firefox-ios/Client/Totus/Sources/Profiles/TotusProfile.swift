// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// A browsing profile: its own cookies and site data, history and proxy. The default profile is the data the app
/// had before profiles existed: `WKWebsiteDataStore.default()` and the original places.db.
struct TotusProfile: Codable, Equatable, Identifiable, Sendable {
    static let defaultID = TotusProxyRoutes.defaultProfileID
    /// The ID of no profile. It never has a proxy set, so nothing made for it connects.
    static let unknownID = UUID(uuid: (255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255))

    let id: UUID
    /// Empty for the default profile until the user names it; it then shows a localized name.
    var name: String
    var color: TotusProfileColor
    var note: String
    /// Nil connects directly.
    var proxy: TotusProxySettings?
    /// Whether the profile's pages warn before opening a site WebKit's safe browsing lists as fraudulent.
    var warnsOfFraudulentWebsites: Bool
    /// Whether a profile other than the default uses the default profile's bookmarks, pinned sites and reading
    /// list rather than its own. Its own stay in its directory while it shares, and show again when it stops.
    var sharesBookmarks: Bool
    let createdAt: Date

    var isDefault: Bool { id == Self.defaultID }

    /// What tabs store as their profile: nil for the default profile, so tabs saved before profiles existed
    /// belong to it.
    var tabProfileID: UUID? { isDefault ? nil : id }

    /// The default profile as it is before the user changes it. It holds data from before profiles existed, so it
    /// has no real creation date.
    static func makeDefault() -> TotusProfile {
        TotusProfile(id: defaultID, name: "", color: .gray, note: "", proxy: nil, createdAt: Date(timeIntervalSince1970: 0))
    }

    init(id: UUID = UUID(),
         name: String,
         color: TotusProfileColor,
         note: String = "",
         proxy: TotusProxySettings? = nil,
         warnsOfFraudulentWebsites: Bool = true,
         sharesBookmarks: Bool = false,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.color = color
        self.note = note
        self.proxy = proxy
        self.warnsOfFraudulentWebsites = warnsOfFraudulentWebsites
        self.sharesBookmarks = sharesBookmarks
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = (try? container.decodeIfPresent(TotusProfileColor.self, forKey: .color)) ?? .gray
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        proxy = try container.decodeIfPresent(TotusProxySettings.self, forKey: .proxy)
        warnsOfFraudulentWebsites = try container.decodeIfPresent(Bool.self, forKey: .warnsOfFraudulentWebsites) ?? true
        sharesBookmarks = try container.decodeIfPresent(Bool.self, forKey: .sharesBookmarks) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
    }

    /// A new profile with this one's settings and proxy, but none of its data: with its own bookmarks it starts
    /// with none. A copy of the default profile shares no bookmarks, as the default profile has its own.
    func duplicate(named name: String, id: UUID = UUID(), createdAt: Date = Date()) -> TotusProfile {
        TotusProfile(id: id,
                     name: name,
                     color: color,
                     note: note,
                     proxy: proxy,
                     warnsOfFraudulentWebsites: warnsOfFraudulentWebsites,
                     sharesBookmarks: !isDefault && sharesBookmarks,
                     createdAt: createdAt)
    }
}

enum TotusProfileColor: String, Codable, CaseIterable, Sendable {
    case blue, green, orange, red, purple, pink, teal, yellow, gray
}

/// Where a profile's connections go. The username and password are not here: they are in the keychain, under the
/// profile's ID, when `hasCredential` is true.
struct TotusProxySettings: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        /// HTTP CONNECT, with plain HTTP to the proxy.
        case http
        /// HTTP CONNECT, with TLS to the proxy.
        case https
        case socks5
    }

    var kind: Kind
    var host: String
    var port: UInt16
    var hasCredential: Bool

    init(kind: Kind, host: String, port: UInt16, hasCredential: Bool = false) {
        self.kind = kind
        self.host = host
        self.port = port
        self.hasCredential = hasCredential
    }

    /// The host without surrounding spaces, and without the brackets of an IPv6 literal.
    var normalizedHost: String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return trimmed }
        return String(trimmed.dropFirst().dropLast())
    }

    var isValid: Bool {
        let host = normalizedHost
        return port != 0
            && !host.isEmpty
            && host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            && !host.contains("/")
    }
}

/// The file listing the profiles. The default profile is always the first entry.
struct TotusProfileList: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    var credentialChangeID: UUID?
    private(set) var profiles: [TotusProfile]

    init(profiles: [TotusProfile]) {
        self.version = Self.currentVersion
        self.profiles = Self.withDefaultFirst(profiles)
    }

    /// Reads a list in the current format: `TotusProfileFileStore` brings older ones up to date first.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        credentialChangeID = try container.decodeIfPresent(UUID.self, forKey: .credentialChangeID)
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
