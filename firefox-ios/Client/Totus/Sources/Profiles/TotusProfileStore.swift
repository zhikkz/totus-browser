// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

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
                                              steps: [1: addFingerprintSettings])

    /// Version 2 added each profile's fingerprint settings and WebRTC mode. A profile without them keeps the real
    /// values and has WebRTC off while it uses a proxy, so the step only records the new version.
    static let addFingerprintSettings: Step = { data in
        guard var list = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TotusProfileListError.unknownVersion(1)
        }
        list["version"] = 2
        return try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])
    }

    private struct Header: Decodable {
        let version: Int?
    }

    /// The version of a saved list. Lists saved before it was recorded have the current version.
    func version(of data: Data) throws -> Int {
        try JSONDecoder.totusProfiles.decode(Header.self, from: data).version ?? currentVersion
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

extension TotusProfileStoring {
    /// The atomic list write commits the change. Recovery is idempotent even if clearing the record failed.
    func load(recovering credentials: TotusProxyCredentialStoring) throws -> TotusProfileList {
        let list = try load()
        guard let undo = try credentials.undoRecord() else { return list }
        if undo.transactionID != list.credentialChangeID {
            try credentials.setCredential(undo.previous, for: undo.profileID)
        }
        try credentials.setUndoRecord(nil)
        return list
    }

    /// One writer, with no suspension between recording the old value and committing the list.
    func save(_ list: TotusProfileList,
              setting value: TotusProxyCredential?,
              for profileID: UUID,
              credentials: TotusProxyCredentialStoring,
              logger: Logger = DefaultLogger.shared) throws -> TotusProfileList {
        let previous = try credentials.credential(for: profileID)
        let undo = TotusCredentialUndo(transactionID: UUID(), profileID: profileID, previous: previous)
        try credentials.setUndoRecord(undo)
        var updated = list
        updated.credentialChangeID = undo.transactionID
        do {
            try credentials.setCredential(value, for: profileID)
        } catch {
            do {
                try credentials.setUndoRecord(nil)
            } catch {
                throw TotusProxyCredentialError.recoveryRequired
            }
            throw error
        }
        do {
            try save(updated)
        } catch {
            // If the write reported an error after replacement, the new list already owns the credential.
            guard let saved = try? load(recovering: credentials) else {
                throw TotusProxyCredentialError.recoveryRequired
            }
            guard saved.credentialChangeID == undo.transactionID else { throw error }
            return updated
        }
        do {
            try credentials.setUndoRecord(nil)
        } catch {
            logger.log("Proxy credential cleanup deferred until next launch.", level: .warning, category: .storage)
        }
        return updated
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
    private let now: @Sendable () -> Date

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// `rootPath` is the profile directory, `Profile.files.rootPath`.
    init(rootPath: String, logger: Logger = DefaultLogger.shared) {
        self.init(directory: URL(fileURLWithPath: rootPath).appendingPathComponent(Self.directoryName),
                  logger: logger)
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
