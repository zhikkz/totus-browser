// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Fetches one file or part of a file. In the app it goes through the tab's profile: its URL session, proxy and
/// cookies.
protocol TotusSegmentFetching: Sendable {
    func data(for resource: TotusMediaResource) async throws -> Data
}

/// Fetches through a session `TotusTabRequests` configured for the tab: its profile's proxy and cookies, and the tab's
/// User-Agent, with the Referer WebKit would send from the page. Asks for the byte range when there is one.
struct TotusTabSegmentFetcher: TotusSegmentFetching {
    enum Error: Swift.Error, Equatable, Sendable {
        case notHTTP
        case status(Int)
        case shortRange
    }

    let session: URLSession
    let setup: TotusTabRequestSetup
    /// The page that plays the media.
    let page: URL?

    func data(for resource: TotusMediaResource) async throws -> Data {
        guard TotusMediaURL.isFetchable(resource.url) else { throw Error.notHTTP }
        var request = URLRequest(url: resource.url)
        if let referer = TotusMediaInspector.referer(page: page, target: resource.url) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let range = resource.byteRange {
            request.setValue(range.httpRangeHeaderValue, forHTTPHeaderField: "Range")
        }
        let prepared = try await setup.prepare(request)
        let (data, response) = try await session.data(for: prepared)
        return try Self.body(data, status: (response as? HTTPURLResponse)?.statusCode ?? 200, range: resource.byteRange)
    }

    /// The requested bytes: the body of a 206, which must be exactly the range, or the range cut from a whole file a
    /// server sent instead.
    static func body(_ data: Data, status: Int, range: TotusByteRange?) throws -> Data {
        guard (200..<300).contains(status) else { throw Error.status(status) }
        guard let range else { return data }
        guard status != 206 else {
            guard Int64(data.count) == range.length else { throw Error.shortRange }
            return data
        }
        guard range.offset >= 0, range.length >= 0, Int64(data.count) >= range.offset + range.length else {
            throw Error.shortRange
        }
        let start = data.startIndex + Int(range.offset)
        return data.subdata(in: start..<start + Int(range.length))
    }
}

/// Downloads a playlist's segments into a folder, one file per segment, and decrypts standard AES-128. A segment is
/// done when its file exists, written in one step, so a stopped download picks up where it stopped.
actor TotusSegmentDownloader {
    struct Progress: Equatable, Sendable {
        let completed: Int
        let total: Int
    }

    enum Error: Swift.Error, Equatable, Sendable {
        /// `segment` is negative for an initialization section: -1 for the first.
        case failed(segment: Int, attempts: Int, reason: String)
        case unusableKey(URL)
    }

    typealias Backoff = @Sendable (_ attempt: Int) async throws -> Void

    private let playlist: TotusMediaPlaylist
    private let folder: URL
    private let fetcher: any TotusSegmentFetching
    private let concurrency: Int
    private let attempts: Int
    private let backoff: Backoff
    private var keys: [URL: Task<Data, any Swift.Error>] = [:]

    /// The initialization sections, each once, in the order the segments use them.
    let initializations: [TotusMediaResource]
    /// The key of each encrypted initialization section.
    private let initializationKeys: [TotusMediaResource: TotusSegmentKey]

    init(
        playlist: TotusMediaPlaylist,
        folder: URL,
        fetcher: any TotusSegmentFetching,
        concurrency: Int = 4,
        attempts: Int = 3,
        backoff: @escaping Backoff = { attempt in
            try await Task.sleep(nanoseconds: UInt64(500_000_000) << UInt64(min(attempt, 4)))
        }
    ) {
        self.playlist = playlist
        self.folder = folder
        self.fetcher = fetcher
        self.concurrency = max(1, concurrency)
        self.attempts = max(1, attempts)
        self.backoff = backoff
        var seen = Set<TotusMediaResource>()
        initializations = playlist.segments.compactMap(\.initialization).filter { seen.insert($0).inserted }
        var keys: [TotusMediaResource: TotusSegmentKey] = [:]
        for segment in playlist.segments {
            guard let initialization = segment.initialization, let key = segment.initializationKey else { continue }
            keys[initialization] = keys[initialization] ?? key
        }
        initializationKeys = keys
    }

    static func segmentFileName(_ index: Int) -> String {
        String(format: "segment-%06d.bin", index)
    }

    static func initializationFileName(_ index: Int) -> String {
        String(format: "init-%03d.bin", index)
    }

    /// Downloads what is missing. `progress` is called after each piece with the segments done so far.
    func run(progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, resource) in initializations.enumerated() {
            let file = folder.appendingPathComponent(Self.initializationFileName(index))
            if !FileManager.default.fileExists(atPath: file.path) {
                var data = try await fetchWithRetries(resource, segment: -1 - index)
                if let key = initializationKeys[resource] {
                    guard let iv = key.iv else { throw Error.unusableKey(key.url) }
                    let keyBytes = try await keyData(for: key.url, segment: -1 - index)
                    data = try TotusAES128.decrypt(data, key: keyBytes, iv: iv)
                }
                try Self.refuseProtected(data)
                try data.write(to: file, options: .atomic)
            }
        }

        let missing = playlist.segments.indices.filter { !isDone($0) }
        var completed = playlist.segments.count - missing.count
        progress(Progress(completed: completed, total: playlist.segments.count))

        try await withThrowingTaskGroup(of: Int.self) { group in
            var pending = missing.makeIterator()
            for _ in 0..<concurrency {
                guard let index = pending.next() else { break }
                group.addTask { try await self.download(index) }
            }
            while try await group.next() != nil {
                completed += 1
                progress(Progress(completed: completed, total: playlist.segments.count))
                if let index = pending.next() {
                    group.addTask { try await self.download(index) }
                }
            }
        }
    }

    /// Joins the downloaded pieces in playback order into `output`: each initialization section before the first
    /// segment that uses it, then the segments.
    func assemble(into output: URL) throws {
        let initializationFiles = Dictionary(
            uniqueKeysWithValues: initializations.enumerated().map { ($1, Self.initializationFileName($0)) }
        )
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        var current: TotusMediaResource?
        for (index, segment) in playlist.segments.enumerated() {
            if let initialization = segment.initialization, initialization != current,
               let name = initializationFiles[initialization] {
                try handle.write(contentsOf: Data(contentsOf: folder.appendingPathComponent(name)))
                current = initialization
            }
            try handle.write(contentsOf: Data(contentsOf: folder.appendingPathComponent(Self.segmentFileName(index))))
        }
    }

    /// Common encryption or DRM found only in the MP4 boxes of a piece stops the download: the content is protected.
    static func refuseProtected(_ data: Data) throws {
        if let marker = TotusMP4Protection.marker(in: data) {
            throw TotusMediaError.protectedContent("mp4 \(marker)")
        }
    }

    private func isDone(_ index: Int) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.segmentFileName(index)).path)
    }

    private func download(_ index: Int) async throws -> Int {
        let segment = playlist.segments[index]
        var data = try await fetchWithRetries(segment.resource, segment: index)
        if let key = segment.key {
            let keyBytes = try await keyData(for: key.url, segment: index)
            data = try TotusAES128.decrypt(data, key: keyBytes, iv: key.initializationVector(forSequence: segment.sequence))
        }
        try Self.refuseProtected(data)
        try data.write(to: folder.appendingPathComponent(Self.segmentFileName(index)), options: .atomic)
        return index
    }

    /// Fetches each key once, even when several segments ask for it at the same time. A failed fetch is not kept.
    private func keyData(for url: URL, segment: Int) async throws -> Data {
        let task: Task<Data, any Swift.Error>
        if let existing = keys[url] {
            task = existing
        } else {
            task = Task { try await self.fetchKey(url, segment: segment) }
            keys[url] = task
        }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            if keys[url] == task {
                keys[url] = nil
            }
            throw error
        }
    }

    private func fetchKey(_ url: URL, segment: Int) async throws -> Data {
        let key = try await fetchWithRetries(TotusMediaResource(url: url), segment: segment)
        guard key.count == 16 else { throw Error.unusableKey(url) }
        return key
    }

    private func fetchWithRetries(_ resource: TotusMediaResource, segment: Int) async throws -> Data {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await fetcher.data(for: resource)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                guard attempt < attempts else {
                    throw Error.failed(segment: segment, attempts: attempt, reason: String(describing: error))
                }
                try await backoff(attempt)
            }
        }
    }
}
