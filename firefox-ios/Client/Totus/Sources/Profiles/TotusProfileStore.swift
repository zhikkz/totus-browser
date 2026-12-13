// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

protocol TotusProfileStoring: Sendable {
    func load() throws -> TotusProfileList
    func save(_ list: TotusProfileList) throws
    /// Deletes the databases of a profile that is gone.
    func removeData(for profileID: UUID) throws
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
    private let logger: Logger

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// `rootPath` is the profile directory, `Profile.files.rootPath`.
    init(rootPath: String, logger: Logger = DefaultLogger.shared) {
        self.init(directory: URL(fileURLWithPath: rootPath).appendingPathComponent(Self.directoryName),
                  logger: logger)
    }

    init(directory: URL, logger: Logger = DefaultLogger.shared) {
        self.directory = directory
        self.logger = logger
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
        return try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: data)
    }

    func save(_ list: TotusProfileList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.totusProfiles.encode(list)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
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
