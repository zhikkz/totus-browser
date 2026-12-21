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

/// Puts the video of one file and the audio of another into one MP4, as they are, keeping how far apart they start:
/// the samples are read and written again without being decoded.
enum TotusMP4Combiner {
    enum Error: Swift.Error, Equatable, Sendable {
        case missingTrack(String)
        case readerFailed(String)
        case writerFailed(String)
    }

    static let stallLimit = Duration.seconds(30)

    static func combine(video: URL, audio: URL, into output: URL) async throws {
        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        var tracks: [TotusMP4CombinedTrack] = []
        for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            tracks.append(try await TotusMP4CombinedTrack(url: url, type: type, writer: writer))
        }
        guard writer.startWriting() else { throw Error.writerFailed(describe(writer)) }
        var earliest: CMTime?
        for track in tracks {
            guard let first = try track.startReading() else { continue }
            earliest = earliest.map { CMTimeMinimum($0, first) } ?? first
        }
        guard let start = earliest else { throw Error.missingTrack("samples") }
        writer.startSession(atSourceTime: start)

        var lastProgress = ContinuousClock.now
        while tracks.contains(where: { !$0.isFinished }) {
            var progressed = false
            for track in tracks where !track.isFinished && track.input.isReadyForMoreMediaData {
                guard try track.appendNext() else { throw Error.writerFailed(describe(writer)) }
                progressed = true
            }
            guard writer.status != .failed else { throw Error.writerFailed(describe(writer)) }
            if progressed {
                lastProgress = .now
            } else {
                guard ContinuousClock.now - lastProgress < stallLimit else {
                    throw Error.writerFailed("the writer took no sample for \(stallLimit)")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw Error.writerFailed(describe(writer)) }
    }

    static func describe(_ writer: AVAssetWriter) -> String {
        writer.error.map { String(describing: $0) } ?? "status \(writer.status.rawValue)"
    }
}

/// One track of a file being combined: read as it is, and written to the new file's input of the same type.
private final class TotusMP4CombinedTrack {
    let input: AVAssetWriterInput
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private var pending: CMSampleBuffer?
    private(set) var isFinished = false

    init(url: URL, type: AVMediaType, writer: AVAssetWriter) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: type).first else {
            throw TotusMP4Combiner.Error.missingTrack(type.rawValue)
        }
        let format = try await track.load(.formatDescriptions).first
        var transform: CGAffineTransform?
        if type == .video {
            transform = try await track.load(.preferredTransform)
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TotusMP4Combiner.Error.readerFailed("cannot read the \(type.rawValue)") }
        reader.add(output)
        let input = AVAssetWriterInput(mediaType: type, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = false
        if let transform {
            input.transform = transform
        }
        guard writer.canAdd(input) else { throw TotusMP4Combiner.Error.writerFailed("cannot add the \(type.rawValue)") }
        writer.add(input)
        self.reader = reader
        self.output = output
        self.input = input
    }

    /// Starts reading; returns when the first sample is shown, nil when the track has none.
    func startReading() throws -> CMTime? {
        guard reader.startReading() else { throw TotusMP4Combiner.Error.readerFailed(describeReader()) }
        pending = try next()
        return pending.map(CMSampleBufferGetPresentationTimeStamp)
    }

    /// Appends the next sample, or marks the input finished once there is none. False when the writer refused it.
    func appendNext() throws -> Bool {
        guard let buffer = try pending ?? next() else {
            input.markAsFinished()
            isFinished = true
            return true
        }
        pending = nil
        return input.append(buffer)
    }

    private func next() throws -> CMSampleBuffer? {
        while let buffer = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(buffer) > 0 { return buffer }
        }
        guard reader.status != .failed else { throw TotusMP4Combiner.Error.readerFailed(describeReader()) }
        return nil
    }

    private func describeReader() -> String {
        reader.error.map { String(describing: $0) } ?? "status \(reader.status.rawValue)"
    }
}
