// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AVFoundation
import Foundation

/// Runs one task: reads its playlist or manifest again, downloads the segments into the task's folder (keeping what
/// an earlier run downloaded), joins them into one file and moves that into Downloads.
///
/// Joining (D40): fragmented MP4 segments are put one after the other; MPEG-TS segments are written into an MP4,
/// or, in codecs an MP4 here cannot hold, kept as one `.ts` file; video and audio that come apart are put together
/// into one MP4.
struct TotusMediaTaskRunner: Sendable {
    enum Error: Swift.Error, Equatable, Sendable {
        /// Video and audio that come apart, one of them in a codec only a `.ts` file keeps.
        case cannotCombine(String)
    }

    typealias Progress = @Sendable (_ completed: Int, _ total: Int) -> Void

    /// Reads a playlist or manifest.
    let read: TotusMediaSelector.Read
    let fetcher: any TotusSegmentFetching
    /// The task's own folder, for its segments and joined files.
    let folder: URL
    let downloads: URL

    /// Returns the file in `downloads`.
    func run(_ task: TotusMediaTask, progress: @escaping Progress) async throws -> URL {
        let selection: TotusMediaSelection
        switch task.kind {
        case .hls:
            selection = try await TotusMediaSelector.hls(source: task.source, option: task.option, read: read)
        case .dash:
            selection = try TotusMediaSelector.dash(try await read(task.source),
                                                    manifestURL: task.source,
                                                    option: task.option)
        }
        let parts = [("video", selection.video)] + (selection.audio.map { [("audio", $0)] } ?? [])
        let total = parts.reduce(0) { $0 + $1.1.segments.count }
        var completed = 0
        var joined: [URL] = []
        for (name, playlist) in parts {
            let segments = folder.appendingPathComponent(name, isDirectory: true)
            let downloader = TotusSegmentDownloader(playlist: playlist, folder: segments, fetcher: fetcher)
            let before = completed
            try await downloader.run { progress(before + $0.completed, total) }
            completed += playlist.segments.count
            joined.append(try await join(playlist,
                                         downloader: downloader,
                                         segments: segments,
                                         name: name,
                                         mayKeepTS: parts.count == 1))
        }
        let file: URL
        if joined.count == 2 {
            file = folder.appendingPathComponent("joined.mp4")
            try await TotusMP4Combiner.combine(video: joined[0], audio: joined[1], into: file)
        } else {
            file = joined[0]
        }
        let destination = try Self.uniqueFile(named: task.name, extension: file.pathExtension, in: downloads)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    /// A file name in `directory` that is not taken, like `name (1).mp4` when `name.mp4` is.
    static func uniqueFile(named name: String, extension pathExtension: String, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var candidate = directory.appendingPathComponent(name).appendingPathExtension(pathExtension)
        var count = 0
        while FileManager.default.fileExists(atPath: candidate.path) {
            count += 1
            candidate = directory.appendingPathComponent("\(name) (\(count))").appendingPathExtension(pathExtension)
        }
        return candidate
    }

    private func join(_ playlist: TotusMediaPlaylist,
                      downloader: TotusSegmentDownloader,
                      segments: URL,
                      name: String,
                      mayKeepTS: Bool) async throws -> URL {
        let output = folder.appendingPathComponent("\(name).mp4")
        if playlist.segments.contains(where: { $0.initialization != nil }) {
            try await downloader.assemble(into: output)
            return output
        }
        let files = playlist.segments.indices.map { index in
            TotusTSRemuxer.Segment(
                file: segments.appendingPathComponent(TotusSegmentDownloader.segmentFileName(index)),
                isDiscontinuity: playlist.segments[index].isDiscontinuity
            )
        }
        do {
            try await TotusTSRemuxer.remux(files, into: output)
            return output
        } catch TotusTSRemuxer.Error.unsupportedStream(let reason) {
            guard mayKeepTS else { throw Error.cannotCombine(reason) }
            let transportStream = folder.appendingPathComponent("\(name).ts")
            try await downloader.assemble(into: transportStream)
            return transportStream
        }
    }
}

/// Puts the video of one file and the audio of another into one MP4, as they are, keeping how far apart they start.
enum TotusMP4Combiner {
    enum Error: Swift.Error, Equatable, Sendable {
        case missingTrack(String)
        case exportUnavailable
    }

    static func combine(video: URL, audio: URL, into output: URL) async throws {
        let composition = AVMutableComposition()
        var parts: [(track: AVAssetTrack, range: CMTimeRange)] = []
        for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: type).first else {
                throw Error.missingTrack(type.rawValue)
            }
            parts.append((track, try await track.load(.timeRange)))
        }
        let start = parts.map { $0.range.start }.min() ?? .zero
        for part in parts {
            guard let track = composition.addMutableTrack(withMediaType: part.track.mediaType,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Error.missingTrack(part.track.mediaType.rawValue) }
            try track.insertTimeRange(part.range, of: part.track, at: part.range.start - start)
        }
        try? FileManager.default.removeItem(at: output)
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw Error.exportUnavailable
        }
        try await export.export(to: output, as: .mp4)
    }
}
