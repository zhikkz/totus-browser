// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AVFoundation
import Foundation

/// Writes the MPEG-TS segments of an HLS stream into one MP4 without re-encoding: one H.264 or HEVC video stream and
/// one AAC audio stream, as they are. Segments after a discontinuity carry on where the ones before end. Anything
/// else, such as MP3 or AC-3 audio or a second audio stream, is refused, so the caller can keep the segments as a
/// `.ts` file instead.
final class TotusTSRemuxer {
    struct Segment: Equatable, Sendable {
        let file: URL
        /// The segment starts after an HLS `EXT-X-DISCONTINUITY`: new tables and timestamps.
        let isDiscontinuity: Bool
    }

    enum Error: Swift.Error, Equatable, Sendable {
        case unsupportedStream(String)
        /// No segment had video or audio Totus can write.
        case noMedia
        case writerFailed(String)
    }

    private enum Kind: String {
        case video
        case audio
    }

    /// A sample with its times in 90 kHz ticks, on the output's timeline once shifted by its segments' offset.
    private struct Timed {
        let data: Data
        let presentation: Int64
        let decode: Int64
        let isSync: Bool
        let format: CMFormatDescription

        func shifted(by offset: Int64) -> Timed {
            Timed(data: data, presentation: presentation + offset, decode: decode + offset, isSync: isSync, format: format)
        }
    }

    private final class Track {
        let kind: Kind
        var codec: TotusTSDemuxer.Codec
        var format: CMFormatDescription?
        var parameterSets: [Data] = []
        var audioConfiguration: TotusAACConfiguration?
        var input: AVAssetWriterInput?
        var waitsForSync = true
        /// The newest sample, until the next one gives its duration.
        var held: Timed?
        var lastDuration: Int64 = 0
        var lastDecode: Int64?
        private var queue: [(sample: Timed, duration: Int64)] = []
        private var head = 0

        init(kind: Kind, codec: TotusTSDemuxer.Codec) {
            self.kind = kind
            self.codec = codec
        }

        var nextDecode: Int64? {
            head < queue.count ? queue[head].sample.decode : nil
        }

        func enqueue(_ sample: Timed, duration: Int64) {
            queue.append((sample, duration))
        }

        func dequeue() -> (sample: Timed, duration: Int64)? {
            guard head < queue.count else { return nil }
            let next = queue[head]
            head += 1
            if head > 256, head * 2 > queue.count {
                queue.removeFirst(head)
                head = 0
            }
            return next
        }
    }

    private static let maxQueuedBytes = 32 << 20
    private static let stallLimit = Duration.seconds(30)
    /// How many segments to read for the formats of every stream before writing without the ones still missing.
    private static let startupSegments = 3

    private let segments: [Segment]
    private let output: URL
    private var nextSegment = 0
    private var inputFinished = false
    private var demuxer = TotusTSDemuxer()
    private var kinds: [UInt16: Kind] = [:]
    private var tracks: [Kind: Track] = [:]
    private var offset: Int64?
    private var timelineEnd: Int64 = 0
    private var sessionStart: Int64 = 0
    private var queuedBytes = 0
    private var writer: AVAssetWriter?
    private var lastProgress = ContinuousClock.now

    /// Writes `segments`, in playback order, into a new file at `output`. On failure nothing is left at `output`.
    static func remux(_ segments: [Segment], into output: URL) async throws {
        let remuxer = TotusTSRemuxer(segments: segments, output: output)
        do {
            try await remuxer.run()
        } catch {
            if let writer = remuxer.writer, writer.status == .writing {
                writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    private init(segments: [Segment], output: URL) {
        self.segments = segments
        self.output = output
    }

    private func run() async throws {
        while true {
            try Task.checkCancellation()
            if writer == nil, isReadyToWrite {
                try startWriting()
            }
            if let track = nextReadyTrack() {
                try append(from: track)
            } else if nextSegment < segments.count {
                if writer == nil || queuedBytes < Self.maxQueuedBytes {
                    try readNextSegment()
                } else {
                    try await waitForWriter()
                }
            } else if !inputFinished {
                try endGroup()
                inputFinished = true
            } else if writer == nil {
                try startWriting()
            } else if tracks.values.contains(where: { $0.nextDecode != nil }) {
                try await waitForWriter()
            } else {
                break
            }
        }
        try await finishWriting()
    }

    // MARK: - Reading

    private var isReadyToWrite: Bool {
        !tracks.isEmpty && (tracks.values.allSatisfy { $0.format != nil } || nextSegment >= Self.startupSegments)
    }

    private func readNextSegment() throws {
        let segment = segments[nextSegment]
        nextSegment += 1
        if segment.isDiscontinuity, nextSegment > 1 {
            try endGroup()
        }
        let samples = try demuxer.feed(Data(contentsOf: segment.file, options: .mappedIfSafe))
        try chooseStreams()
        try accept(samples)
    }

    /// Ends the segments since the last discontinuity: their last samples get the duration of the one before.
    private func endGroup() throws {
        try accept(demuxer.finish())
        for track in tracks.values {
            if let held = track.held {
                let duration = track.lastDuration > 0 ? track.lastDuration : defaultDuration(of: track)
                enqueue(held, duration: duration, on: track)
                track.held = nil
            }
            track.waitsForSync = true
        }
        demuxer = TotusTSDemuxer()
        kinds = [:]
        offset = nil
    }

    private func chooseStreams() throws {
        guard kinds.isEmpty, !demuxer.streams.isEmpty else { return }
        for stream in demuxer.streams {
            let kind: Kind
            switch stream.codec {
            case .h264, .hevc: kind = .video
            case .aac: kind = .audio
            case .other(let type): throw Error.unsupportedStream("stream type 0x" + String(type, radix: 16))
            }
            guard !kinds.values.contains(kind) else { throw Error.unsupportedStream("more than one \(kind) stream") }
            kinds[stream.pid] = kind
            if let track = tracks[kind] {
                track.codec = stream.codec
            } else {
                guard writer == nil else { throw Error.unsupportedStream("\(kind) that starts after the first segments") }
                tracks[kind] = Track(kind: kind, codec: stream.codec)
            }
        }
    }

    private func accept(_ samples: [TotusTSDemuxer.Sample]) throws {
        var accepted: [(track: Track, sample: Timed)] = []
        for sample in samples {
            guard let kind = kinds[sample.pid] else { continue }
            guard let track = tracks[kind] else {
                throw Error.unsupportedStream("\(kind) that starts after the first segments")
            }
            if let format = try format(for: sample, on: track) {
                accepted.append((track, Timed(data: sample.data,
                                              presentation: sample.presentationTime,
                                              decode: sample.decodeTime,
                                              isSync: sample.isSync,
                                              format: format)))
            }
        }
        guard !accepted.isEmpty else { return }
        let offset = self.offset ?? groupOffset(for: accepted)
        self.offset = offset

        for (track, sample) in accepted {
            let timed = sample.shifted(by: offset)
            if let held = track.held {
                let duration = timed.decode - held.decode
                guard duration > 0 else { continue }
                enqueue(held, duration: duration, on: track)
                track.lastDuration = duration
            }
            track.held = timed
            track.lastDecode = timed.decode
        }
    }

    /// The format the sample is written with, or nil to leave it out: video until a sync sample with its parameter
    /// sets starts the segments since the last discontinuity, and audio without a readable configuration.
    private func format(for sample: TotusTSDemuxer.Sample, on track: Track) throws -> CMFormatDescription? {
        switch track.kind {
        case .video:
            if track.waitsForSync {
                let parameterSets = demuxer.parameterSets
                guard sample.isSync, !parameterSets.isEmpty else { return nil }
                if parameterSets != track.parameterSets || track.format == nil {
                    track.format = try TotusMP4Formats.video(track.codec, parameterSets: parameterSets)
                    track.parameterSets = parameterSets
                }
                track.waitsForSync = false
            }
        case .audio:
            guard let configuration = demuxer.audioConfiguration else { return nil }
            if configuration != track.audioConfiguration || track.format == nil {
                track.format = try TotusMP4Formats.audio(configuration)
                track.audioConfiguration = configuration
            }
        }
        return track.format
    }

    /// The first segments start the timeline at 0. Later ones, after a discontinuity, start where the timeline ends,
    /// and after each track's last sample.
    private func groupOffset(for samples: [(track: Track, sample: Timed)]) -> Int64 {
        let earliestPresentation = samples.map { $0.sample.presentation }.min() ?? 0
        guard tracks.values.contains(where: { $0.lastDecode != nil }) else {
            let offset = -(samples.map { $0.sample.decode }.min() ?? 0)
            sessionStart = earliestPresentation + offset
            return offset
        }
        var offset = timelineEnd - earliestPresentation
        for (track, sample) in samples {
            if let lastDecode = track.lastDecode {
                offset = max(offset, lastDecode + 1 - sample.decode)
            }
        }
        return offset
    }

    private func enqueue(_ sample: Timed, duration: Int64, on track: Track) {
        track.enqueue(sample, duration: duration)
        queuedBytes += sample.data.count
        timelineEnd = max(timelineEnd, sample.presentation + duration)
    }

    private func defaultDuration(of track: Track) -> Int64 {
        guard track.kind == .audio, let sampleRate = track.audioConfiguration?.sampleRate else {
            return TotusTSDemuxer.clockRate / 30
        }
        return 1024 * TotusTSDemuxer.clockRate / Int64(sampleRate)
    }

    // MARK: - Writing

    private func startWriting() throws {
        let usable = tracks.filter { $0.value.format != nil }
        guard !usable.isEmpty else { throw Error.noMedia }
        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        for kind in [Kind.video, .audio] {
            guard let track = usable[kind], let format = track.format else { continue }
            let input = AVAssetWriterInput(mediaType: kind == .video ? .video : .audio,
                                           outputSettings: nil,
                                           sourceFormatHint: format)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw Error.writerFailed("cannot add the \(kind) track") }
            writer.add(input)
            track.input = input
        }
        guard writer.startWriting() else { throw Error.writerFailed(Self.describe(writer)) }
        writer.startSession(atSourceTime: Self.time(sessionStart))
        tracks = usable
        self.writer = writer
        lastProgress = .now
    }

    /// The ready track whose next sample decodes first.
    private func nextReadyTrack() -> Track? {
        guard writer != nil else { return nil }
        return tracks.values
            .filter { $0.nextDecode != nil && $0.input?.isReadyForMoreMediaData == true }
            .min { ($0.nextDecode ?? .max) < ($1.nextDecode ?? .max) }
    }

    private func append(from track: Track) throws {
        guard let writer, let input = track.input, let next = track.dequeue() else { return }
        let sample = next.sample
        queuedBytes -= sample.data.count
        let timing = CMSampleTimingInfo(duration: Self.time(next.duration),
                                        presentationTimeStamp: Self.time(sample.presentation),
                                        decodeTimeStamp: track.kind == .video ? Self.time(sample.decode) : .invalid)
        let buffer = try TotusMP4Formats.sampleBuffer(sample.data,
                                                      format: sample.format,
                                                      timing: timing,
                                                      isSync: sample.isSync)
        guard input.append(buffer) else { throw Error.writerFailed(Self.describe(writer)) }
        lastProgress = .now
    }

    private func waitForWriter() async throws {
        if let writer, writer.status == .failed {
            throw Error.writerFailed(Self.describe(writer))
        }
        guard ContinuousClock.now - lastProgress < Self.stallLimit else {
            throw Error.writerFailed("the writer took no sample for \(Self.stallLimit)")
        }
        try await Task.sleep(for: .milliseconds(10))
    }

    private func finishWriting() async throws {
        guard let writer else { throw Error.noMedia }
        for track in tracks.values {
            track.input?.markAsFinished()
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw Error.writerFailed(Self.describe(writer)) }
    }

    private static func time(_ ticks: Int64) -> CMTime {
        CMTime(value: ticks, timescale: CMTimeScale(TotusTSDemuxer.clockRate))
    }

    private static func describe(_ writer: AVAssetWriter) -> String {
        writer.error.map { String(describing: $0) } ?? "status \(writer.status.rawValue)"
    }
}
