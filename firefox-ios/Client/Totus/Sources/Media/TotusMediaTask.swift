// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// A download of an HLS or DASH stream (M7). It is kept until it finishes and its file is in Downloads, or until the
/// person deletes it; one from a private tab is never written to disk.
struct TotusMediaTask: Codable, Equatable, Identifiable, Sendable {
    enum Phase: Codable, Equatable, Sendable {
        /// Starts when nothing else downloads and the app is in the foreground.
        case waiting
        case downloading
        case paused
        /// The segments are being joined into one file.
        case joining
        case failed(String)
        /// 受保护内容，不支持下载: the playlist or a segment showed DRM when the task ran.
        case protected(String)
    }

    enum Kind: String, Codable, Sendable {
        case hls
        case dash
    }

    let id: UUID
    let created: Date
    let kind: Kind
    /// The playlist or manifest picked in the video list.
    let source: URL
    let option: TotusMediaOption
    /// The page that played it, for the Referer of every request.
    let page: URL?
    /// The file name, without its extension.
    let name: String
    /// nil is the default profile.
    let profileID: UUID?
    let isPrivate: Bool
    /// The tab's own User-Agent; nil is the standard one.
    let customUserAgent: String?
    var phase: Phase
    var completedSegments: Int
    var totalSegments: Int

    init(id: UUID = UUID(),
         created: Date = Date(),
         kind: Kind,
         source: URL,
         option: TotusMediaOption,
         page: URL?,
         name: String,
         profileID: UUID?,
         isPrivate: Bool,
         customUserAgent: String?) {
        self.id = id
        self.created = created
        self.kind = kind
        self.source = source
        self.option = option
        self.page = page
        self.name = name
        self.profileID = profileID
        self.isPrivate = isPrivate
        self.customUserAgent = customUserAgent
        phase = .waiting
        completedSegments = 0
        totalSegments = 0
    }

    var isActive: Bool {
        phase == .downloading || phase == .joining
    }

    /// Failed, so it can be tried again.
    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// The file name for a stream picked on a page: the page's title, else the last part of the stream's path,
    /// without characters a file name cannot have.
    static func name(title: String?, source: URL) -> String {
        let fromTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = fromTitle.isEmpty ? source.deletingPathExtension().lastPathComponent : fromTitle
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
        let replaced = String(String.UnicodeScalarView(base.unicodeScalars.map { forbidden.contains($0) ? "_" : $0 }))
        let cleaned = replaced.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? "video" : String(cleaned.prefix(100))
    }
}

extension TotusMediaTask {
    /// A task for one version of a stream picked in the video list, with the tab's profile and User-Agent. nil for a
    /// whole file, which downloads like any other file.
    init?(candidate: TotusMediaCandidate,
          option: TotusMediaOption,
          page: URL?,
          title: String?,
          context: TotusTabRequestContext) {
        let kind: Kind
        switch candidate.kind {
        case .hls: kind = .hls
        case .dash: kind = .dash
        case .file: return nil
        }
        var customUserAgent: String?
        if case .tab(let userAgent) = context.userAgent {
            customUserAgent = userAgent
        }
        self.init(kind: kind,
                  source: candidate.url,
                  option: option,
                  page: page,
                  name: Self.name(title: title, source: candidate.url),
                  profileID: context.profileID,
                  isPrivate: context.isPrivate,
                  customUserAgent: customUserAgent)
    }
}

struct TotusMediaTaskList: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    var tasks: [TotusMediaTask]
}

enum TotusMediaTaskStoreError: Error, Equatable {
    case newerVersion(Int)
}

/// Keeps the tasks in `Application Support/Totus/MediaDownloads/tasks.json` and each one's downloaded segments in a
/// folder named after its ID, kept out of backups.
struct TotusMediaTaskStore: Sendable {
    static let fileName = "tasks.json"

    static var standard: TotusMediaTaskStore {
        TotusMediaTaskStore(directory: URL.applicationSupportDirectory
            .appendingPathComponent("Totus", isDirectory: true)
            .appendingPathComponent("MediaDownloads", isDirectory: true))
    }

    let directory: URL

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    func folder(of id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// The tasks saved last, none when there is no file yet.
    func load() throws -> [TotusMediaTask] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return []
        }
        let version = try JSONDecoder().decode(Version.self, from: data).version
        guard version <= TotusMediaTaskList.currentVersion else {
            throw TotusMediaTaskStoreError.newerVersion(version)
        }
        return try JSONDecoder.totusProfiles.decode(TotusMediaTaskList.self, from: data).tasks
    }

    /// Saves all but the private tasks.
    func save(_ tasks: [TotusMediaTask]) throws {
        try makeDirectory()
        let list = TotusMediaTaskList(version: TotusMediaTaskList.currentVersion, tasks: tasks.filter { !$0.isPrivate })
        try JSONEncoder.totusProfiles.encode(list)
            .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Deletes the folders of tasks not in `ids`: those of private tasks from an earlier launch, and any left over.
    func removeFolders(except ids: Set<UUID>) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                     includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for url in contents where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let id = UUID(uuidString: url.lastPathComponent), ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func makeFolder(of id: UUID) throws -> URL {
        try makeDirectory()
        let folder = folder(of: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func makeDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try url.setResourceValues(values)
    }

    private struct Version: Decodable {
        let version: Int
    }
}
