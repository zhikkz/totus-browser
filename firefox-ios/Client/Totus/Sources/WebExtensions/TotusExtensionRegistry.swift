// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// An extension installed in Totus.
struct TotusInstalledExtension: Codable, Equatable, Sendable, Identifiable {
    enum Source: String, Codable, Sendable {
        case chromeWebStore
        case firefoxAddons
        case file
    }

    /// Names the extension's folder and its context in WebKit, so its storage stays with it across updates.
    let id: UUID
    var source: Source
    /// The Chrome Web Store ID or the Firefox add-on slug, to look for updates.
    var storeID: String?
    var name: String
    var version: String
    var manifestVersion: Int
    var isEnabled: Bool
    /// The profiles whose pages it runs in.
    var profileIDs: Set<UUID>
    var runsInPrivateTabs: Bool
    /// The API permissions the person granted.
    var grantedPermissions: [String]
    /// The match patterns the person granted.
    var grantedHostPatterns: [String]
    var installedAt: Date

    func runs(inProfile profileID: UUID) -> Bool {
        isEnabled && profileIDs.contains(profileID)
    }

    /// The identifier WebKit knows the extension by, which pages read as `browser.runtime.id`, and the host of its
    /// pages' address.
    var contextIdentifier: String { id.uuidString.lowercased() }
}

struct TotusExtensionList: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let empty = TotusExtensionList(version: currentVersion, extensions: [])

    var version: Int
    var extensions: [TotusInstalledExtension]

    func installed(withID id: UUID) -> TotusInstalledExtension? {
        extensions.first { $0.id == id }
    }

    /// Takes the profile out of every extension, as deleting it does.
    mutating func removeProfile(_ profileID: UUID) {
        for index in extensions.indices {
            extensions[index].profileIDs.remove(profileID)
        }
    }
}

enum TotusExtensionRegistryError: Error, Equatable {
    case newerVersion(Int)
}

/// Keeps installed extensions in `Application Support/Totus/Extensions`: each one's files in a folder named after
/// its ID, and the list in `extensions.json`.
struct TotusExtensionRegistry: Sendable {
    static let fileName = "extensions.json"

    static var standard: TotusExtensionRegistry {
        TotusExtensionRegistry(directory: URL.applicationSupportDirectory
            .appendingPathComponent("Totus", isDirectory: true)
            .appendingPathComponent("Extensions", isDirectory: true))
    }

    let directory: URL

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// Where a package waits, unpacked, until the person confirms installing it.
    var stagingDirectory: URL { directory.appendingPathComponent(".staging", isDirectory: true) }

    func folder(of id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// The empty list when nothing is installed yet.
    func load() throws -> TotusExtensionList {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .empty
        }
        let version = try JSONDecoder().decode(Version.self, from: data).version
        guard version <= TotusExtensionList.currentVersion else {
            throw TotusExtensionRegistryError.newerVersion(version)
        }
        return try JSONDecoder.totusProfiles.decode(TotusExtensionList.self, from: data)
    }

    func save(_ list: TotusExtensionList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder.totusProfiles.encode(list)
            .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private struct Version: Decodable {
        let version: Int
    }
}
