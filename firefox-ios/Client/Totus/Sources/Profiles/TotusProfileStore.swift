// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Security

protocol TotusProfileStoring: Sendable {
    /// Throws `TotusProfileListError.newerVersion` for a list a newer version of the app wrote.
    func load() throws -> TotusProfileList
    func save(_ list: TotusProfileList) throws
    /// Deletes the databases of a profile that is gone.
    func removeData(for profileID: UUID) throws
    /// The profiles that have databases, whether or not the list names them.
    func profileIDsWithData() throws -> [UUID]
    /// Renames the saved list, so that a new one can be written and the old one examined.
    func moveListAside() throws
}

enum TotusProfileListError: Error, Equatable {
    /// The list was written by a newer version of the app, in a format this one does not know.
    case newerVersion(Int)
    /// The list's format is older than this version knows how to bring up to date.
    case unknownVersion(Int)
}

/// Brings a profile list written by an older version up to the current format, one version at a time.
struct TotusProfileListMigrator: Sendable {
    typealias Step = @Sendable (Data) throws -> Data

    let currentVersion: Int
    /// The step that turns a list of version `key` into one of version `key + 1`.
    let steps: [Int: Step]

    static let app = TotusProfileListMigrator(currentVersion: TotusProfileList.currentVersion,
                                              steps: [1: addFingerprintSettings, 2: removeNetworkOverrides])

    /// Missing fingerprint and WebRTC settings use the defaults.
    static let addFingerprintSettings: Step = { data in
        guard var list = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TotusProfileListError.unknownVersion(1)
        }
        list["version"] = 2
        return try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])
    }

    static let removeNetworkOverrides: Step = { data in
        guard var list = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var profiles = list["profiles"] as? [[String: Any]] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for index in profiles.indices {
            if let old = profiles[index].removeValue(forKey: "proxy"), !(old is NSNull) {
                profiles[index]["webRTC"] = "off"
                list["needsNetworkConsent"] = true
            }
        }
        list.removeValue(forKey: "credentialChangeID")
        list["profiles"] = profiles
        list["version"] = 3
        return try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])
    }

    private struct Header: Decodable {
        let version: Int?
    }

    /// The version of a saved list. Unversioned lists also need the migration.
    func version(of data: Data) throws -> Int {
        try JSONDecoder.totusProfiles.decode(Header.self, from: data).version ?? 1
    }

    func migrate(_ data: Data, from version: Int) throws -> Data {
        guard version <= currentVersion else { throw TotusProfileListError.newerVersion(version) }
        var migrated = data
        for step in version..<currentVersion {
            guard let migration = steps[step] else { throw TotusProfileListError.unknownVersion(version) }
            migrated = try migration(migrated)
        }
        guard try self.version(of: migrated) == currentVersion else {
            throw TotusProfileListError.unknownVersion(version)
        }
        return migrated
    }
}

/// Keeps the profile list in `profiles.json` inside the app's profile directory. Per-profile data lives next to
/// it, in a directory named after the profile's ID.
struct TotusProfileFileStore: TotusProfileStoring {
    static let directoryName = "totus"
    static let fileName = "profiles.json"

    let directory: URL
    private let migrator: TotusProfileListMigrator
    private let logger: Logger
    private var cleansLegacyKeychain = false
    private let now: @Sendable () -> Date

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// `rootPath` is the profile directory, `Profile.files.rootPath`.
    init(rootPath: String, logger: Logger = DefaultLogger.shared) {
        self.init(directory: URL(fileURLWithPath: rootPath).appendingPathComponent(Self.directoryName),
                  logger: logger)
        cleansLegacyKeychain = true
    }

    init(directory: URL,
         migrator: TotusProfileListMigrator = .app,
         logger: Logger = DefaultLogger.shared,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.migrator = migrator
        self.logger = logger
        self.now = now
    }

    /// The directory for a profile's own databases. The default profile has none: it uses the original ones.
    func dataDirectory(for profileID: UUID) -> URL? {
        guard profileID != TotusProfile.defaultID else { return nil }
        return directory.appendingPathComponent(profileID.uuidString, isDirectory: true)
    }

    /// Only a new profile directory may start direct. Keep unreadable files in place across launches.
    func load() throws -> TotusProfileList {
        let list = try readList()
        if cleansLegacyKeychain {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "totus.proxy-credential",
                kSecAttrSynchronizable as String: false,
            ]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound {
                logger.log("Legacy keychain cleanup deferred until next launch.", level: .warning, category: .storage)
            }
        }
        return list
    }

    private func readList() throws -> TotusProfileList {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            do {
                let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                guard files.isEmpty else {
                    logger.log("Missing profile list in an existing directory.", level: .warning, category: .storage)
                    throw CocoaError(.fileReadCorruptFile)
                }
            } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
                return .initial
            }
            return .initial
        }
        let version = try migrator.version(of: data)
        if version > migrator.currentVersion { throw TotusProfileListError.newerVersion(version) }
        guard version < migrator.currentVersion else {
            return try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: data)
        }
        let list = try JSONDecoder.totusProfiles.decode(TotusProfileList.self,
                                                        from: migrator.migrate(data, from: version))
        // The original stays next to the list before the list is replaced, as the version that wrote it saved it.
        try write(data, to: aside("v\(version)"), replacing: false)
        try save(list)
        logger.log("The profile list was brought from version \(version) to \(migrator.currentVersion).",
                   level: .info,
                   category: .storage)
        return list
    }

    func save(_ list: TotusProfileList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(try JSONEncoder.totusProfiles.encode(list), to: fileURL, replacing: true)
    }

    func moveListAside() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.moveItem(at: fileURL, to: aside("unreadable"))
    }

    func profileIDsWithData() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .compactMap(UUID.init(uuidString:))
            .filter { $0 != TotusProfile.defaultID }
    }

    /// A new file next to the list, `profiles-<label>-<time>.json`.
    private func aside(_ label: String) -> URL {
        let stamp = Int(now().timeIntervalSince1970)
        var url = directory.appendingPathComponent("profiles-\(label)-\(stamp).json")
        var copy = 1
        while FileManager.default.fileExists(atPath: url.path) {
            copy += 1
            url = directory.appendingPathComponent("profiles-\(label)-\(stamp)-\(copy).json")
        }
        return url
    }

    private func write(_ data: Data, to url: URL, replacing: Bool) throws {
        let options: Data.WritingOptions = replacing ? .atomic : .withoutOverwriting
        try data.write(to: url, options: [options, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Deletes a profile's databases.
    func removeData(for profileID: UUID) throws {
        guard let dataDirectory = dataDirectory(for: profileID),
              FileManager.default.fileExists(atPath: dataDirectory.path) else { return }
        try FileManager.default.removeItem(at: dataDirectory)
    }
}

extension JSONEncoder {
    static var totusProfiles: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var totusProfiles: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
