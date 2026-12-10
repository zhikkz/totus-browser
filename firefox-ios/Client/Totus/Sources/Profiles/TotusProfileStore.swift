// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

protocol TotusProfileStoring: Sendable {
    func load() -> TotusProfileList
    func save(_ list: TotusProfileList) throws
    /// Deletes the databases of a profile that is gone.
    func removeData(for profileID: UUID) throws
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

    /// The saved list, or one with only the default profile. A file that cannot be read is moved aside, not
    /// overwritten, so its profiles can still be recovered.
    func load() -> TotusProfileList {
        guard let data = try? Data(contentsOf: fileURL) else { return .initial }
        do {
            return try JSONDecoder.totusProfiles.decode(TotusProfileList.self, from: data)
        } catch {
            let aside = directory.appendingPathComponent("profiles-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            logger.log("The profile list could not be read and was moved to \(aside.lastPathComponent): \(error)",
                       level: .warning,
                       category: .storage)
            return .initial
        }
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
