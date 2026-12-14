// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Exported profiles: their settings and proxies, never a proxy's username or password, and cookies only when
/// the user asks for them. The fingerprint settings keep their seed, so an imported profile reads the same noisy
/// canvas, WebGL and audio data.
struct TotusProfileExportFile: Codable, Equatable, Sendable {
    static let formatName = "totus.profiles"
    /// 2 added the fingerprint settings and WebRTC mode, which an older version would drop on import.
    static let currentVersion = 2

    struct Entry: Codable, Equatable, Sendable {
        var name: String
        var color: TotusProfileColor
        var note: String
        var proxy: Proxy?
        var warnsOfFraudulentWebsites: Bool
        /// The setting only: an export holds no bookmarks.
        var sharesBookmarks: Bool
        var fingerprint: TotusFingerprintSettings?
        var webRTC: TotusWebRTCMode
        /// Nil when the export left cookies out.
        var cookies: [TotusExportedCookie]?

        init(name: String,
             color: TotusProfileColor,
             note: String,
             proxy: Proxy?,
             warnsOfFraudulentWebsites: Bool = true,
             sharesBookmarks: Bool = false,
             fingerprint: TotusFingerprintSettings? = nil,
             webRTC: TotusWebRTCMode = .offWhenProxied,
             cookies: [TotusExportedCookie]?) {
            self.name = name
            self.color = color
            self.note = note
            self.proxy = proxy
            self.warnsOfFraudulentWebsites = warnsOfFraudulentWebsites
            self.sharesBookmarks = sharesBookmarks
            self.fingerprint = fingerprint
            self.webRTC = webRTC
            self.cookies = cookies
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            color = (try? container.decodeIfPresent(TotusProfileColor.self, forKey: .color)) ?? .gray
            note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
            proxy = try container.decodeIfPresent(Proxy.self, forKey: .proxy)
            warnsOfFraudulentWebsites = try container.decodeIfPresent(Bool.self, forKey: .warnsOfFraudulentWebsites)
                ?? true
            sharesBookmarks = try container.decodeIfPresent(Bool.self, forKey: .sharesBookmarks) ?? false
            fingerprint = try container.decodeIfPresent(TotusFingerprintSettings.self, forKey: .fingerprint)
            webRTC = (try? container.decodeIfPresent(TotusWebRTCMode.self, forKey: .webRTC)) ?? .offWhenProxied
            cookies = try container.decodeIfPresent([TotusExportedCookie].self, forKey: .cookies)
        }
    }

    struct Proxy: Codable, Equatable, Sendable {
        var kind: TotusProxySettings.Kind
        var host: String
        var port: UInt16
        /// Whether the proxy took a username and password, which have to be entered again after an import.
        var needsCredential: Bool
    }

    var format: String
    var version: Int
    var exportedAt: Date
    var profiles: [Entry]

    init(exportedAt: Date, profiles: [Entry]) {
        format = Self.formatName
        version = Self.currentVersion
        self.exportedAt = exportedAt
        self.profiles = profiles
    }
}

enum TotusProfileImportError: Error, Equatable {
    case notAProfileFile
    case newerVersion
}

struct TotusProfileImportSummary: Equatable {
    var profiles: [TotusProfile]
    /// How many imported proxies need their username and password entered again.
    var credentialsToEnter: Int
}

/// A cookie as an export keeps it.
struct TotusExportedCookie: Codable, Equatable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expiresAt: Date?
    var isSecure: Bool
    var isHTTPOnly: Bool
    /// `lax`, `strict` or nil.
    var sameSite: String?

    init(_ cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        expiresAt = cookie.expiresDate
        isSecure = cookie.isSecure
        isHTTPOnly = cookie.isHTTPOnly
        sameSite = cookie.sameSitePolicy.map { $0 == .sameSiteStrict ? "strict" : "lax" }
    }

    var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
        ]
        if let expiresAt { properties[.expires] = expiresAt }
        if isSecure { properties[.secure] = "TRUE" }
        if isHTTPOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        switch sameSite {
        case "strict": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
        case "lax": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
        default: break
        }
        return HTTPCookie(properties: properties)
    }
}

/// The cookies of each profile's website data.
@MainActor
protocol TotusProfileCookieStoring {
    func cookies(ofProfile profileID: UUID?) async -> [HTTPCookie]
    func setCookies(_ cookies: [HTTPCookie], forProfile profileID: UUID?) async
}

@MainActor
struct TotusWebsiteDataCookies: TotusProfileCookieStoring {
    let dataStores: TotusWebsiteDataStores

    func cookies(ofProfile profileID: UUID?) async -> [HTTPCookie] {
        await dataStores.store(forProfile: profileID, isPrivate: false).httpCookieStore.allCookies()
    }

    func setCookies(_ cookies: [HTTPCookie], forProfile profileID: UUID?) async {
        let cookieStore = dataStores.store(forProfile: profileID, isPrivate: false).httpCookieStore
        for cookie in cookies {
            await cookieStore.setCookie(cookie)
        }
    }
}

/// Writes profiles to an export file and adds the profiles of one.
@MainActor
struct TotusProfileTransfer {
    let manager: TotusProfileManager
    let cookies: TotusProfileCookieStoring

    init(manager: TotusProfileManager = .shared,
         cookies: TotusProfileCookieStoring = TotusWebsiteDataCookies(dataStores: .shared)) {
        self.manager = manager
        self.cookies = cookies
    }

    func export(_ profileIDs: Set<UUID>,
                includingCookies: Bool,
                exportedAt: Date = Date()) async -> TotusProfileExportFile {
        var entries: [TotusProfileExportFile.Entry] = []
        for profile in manager.profiles where profileIDs.contains(profile.id) {
            let proxy = profile.proxy.map {
                TotusProfileExportFile.Proxy(kind: $0.kind,
                                             host: $0.host,
                                             port: $0.port,
                                             needsCredential: $0.hasCredential)
            }
            var exportedCookies: [TotusExportedCookie]?
            if includingCookies {
                exportedCookies = await cookies.cookies(ofProfile: profile.tabProfileID).map(TotusExportedCookie.init)
            }
            entries.append(TotusProfileExportFile.Entry(name: TotusProfilesModel.displayName(of: profile),
                                                        color: profile.color,
                                                        note: profile.note,
                                                        proxy: proxy,
                                                        warnsOfFraudulentWebsites: profile.warnsOfFraudulentWebsites,
                                                        sharesBookmarks: !profile.isDefault && profile.sharesBookmarks,
                                                        fingerprint: profile.fingerprint,
                                                        webRTC: profile.webRTC,
                                                        cookies: exportedCookies))
        }
        return TotusProfileExportFile(exportedAt: exportedAt, profiles: entries)
    }

    /// Reads an export file. Its profiles have not been added yet.
    static func read(_ data: Data) throws -> TotusProfileExportFile {
        guard let file = try? JSONDecoder.totusProfiles.decode(TotusProfileExportFile.self, from: data),
              file.format == TotusProfileExportFile.formatName else {
            throw TotusProfileImportError.notAProfileFile
        }
        guard file.version <= TotusProfileExportFile.currentVersion else { throw TotusProfileImportError.newerVersion }
        return file
    }

    /// Adds each profile of the file as a new profile, with its cookies. Nothing replaces an existing profile, the
    /// default one included.
    func importProfiles(from file: TotusProfileExportFile,
                        now: Date = Date()) async throws -> TotusProfileImportSummary {
        var summary = TotusProfileImportSummary(profiles: [], credentialsToEnter: 0)
        for entry in file.profiles {
            let proxy = entry.proxy.map { TotusProxySettings(kind: $0.kind, host: $0.host, port: $0.port) }
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let profile = TotusProfile(name: name.isEmpty ? TotusStrings.Profiles.defaultName : name,
                                       color: entry.color,
                                       note: entry.note,
                                       proxy: proxy,
                                       warnsOfFraudulentWebsites: entry.warnsOfFraudulentWebsites,
                                       sharesBookmarks: entry.sharesBookmarks,
                                       fingerprint: entry.fingerprint,
                                       webRTC: entry.webRTC,
                                       createdAt: now)
            try await manager.save(profile)
            let imported = (entry.cookies ?? []).compactMap(\.httpCookie)
            if !imported.isEmpty {
                await cookies.setCookies(imported, forProfile: profile.tabProfileID)
            }
            summary.profiles.append(profile)
            if entry.proxy?.needsCredential == true {
                summary.credentialsToEnter += 1
            }
        }
        return summary
    }
}

/// An export file for SwiftUI's file exporter.
struct TotusProfileExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    let data: Data

    init(file: TotusProfileExportFile) throws {
        data = try JSONEncoder.totusProfiles.encode(file)
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
