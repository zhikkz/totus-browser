// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AVFoundation
import XCTest

@testable import Client

final class TotusTSRemuxerTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusTSRemuxerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    func testFixtures_demuxIntoTheirFramesAndParameterSets() throws {
        var demuxer = TotusTSDemuxer()

        let samples = try demuxer.feed(TotusMediaFixtures.h264First) + demuxer.finish()

        let videoPID = try XCTUnwrap(demuxer.streams.first { $0.codec == .h264 }?.pid)
        let video = samples.filter { $0.pid == videoPID }
        XCTAssertEqual(video.count, 10)
        XCTAssertEqual(video.filter(\.isSync).count, 1)
        XCTAssertEqual(video.first?.presentationTime, 144_000)
        XCTAssertEqual(video.first?.decodeTime, 126_000)
        XCTAssertEqual(samples.count - video.count, 19, "AAC frames")
        XCTAssertEqual(demuxer.parameterSets.count, 2)
        XCTAssertEqual(demuxer.audioConfiguration,
                       TotusAACConfiguration(objectType: 2, frequencyIndex: 7, channelConfiguration: 1))
    }

    func testH264AndAAC_becomeOneMP4ThatPlays() async throws {
        let output = try await remux([(TotusMediaFixtures.h264First, false), (TotusMediaFixtures.h264Second, false)])
        let asset = AVURLAsset(url: output)

        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.09, accuracy: 0.1)
        let video = try await onlyTrack(of: asset, type: .video)
        let videoFormats = try await video.load(.formatDescriptions)
        let videoFormat = try XCTUnwrap(videoFormats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(videoFormat), kCMVideoCodecType_H264)
        let size = try await video.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 64, height: 64))
        XCTAssertEqual(try samples(of: video, in: asset), 20)
        let audio = try await onlyTrack(of: asset, type: .audio)
        let audioFormats = try await audio.load(.formatDescriptions)
        let audioFormat = try XCTUnwrap(audioFormats.first)
        let basic = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee)
        XCTAssertEqual(basic.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(basic.mSampleRate, 22_050)
        XCTAssertEqual(basic.mChannelsPerFrame, 1)
        let decoded = try samples(of: audio, in: asset, decodedTo: kAudioFormatLinearPCM)
        XCTAssertGreaterThan(decoded, 40_000, "45 AAC frames of 1,024 samples decode")
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(value: 3, timescale: 2)).image
        XCTAssertEqual(frame.width, 64)
    }

    func testHEVC_keepsItsCodec() async throws {
        let output = try await remux([(TotusMediaFixtures.hevc, false)])
        let asset = AVURLAsset(url: output)

        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.07, accuracy: 0.1)
        let video = try await onlyTrack(of: asset, type: .video)
        let formats = try await video.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
        XCTAssertEqual(try samples(of: video, in: asset), 10)
        _ = try await onlyTrack(of: asset, type: .audio)
    }

    func testDiscontinuity_carriesOnFromTheEndOfTheSegmentsBefore() async throws {
        let output = try await remux([(TotusMediaFixtures.h264Second, false), (TotusMediaFixtures.h264First, true)])
        let asset = AVURLAsset(url: output)

        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.25, accuracy: 0.1, "The second segment's earlier timestamps follow the first's")
        let video = try await onlyTrack(of: asset, type: .video)
        XCTAssertEqual(try samples(of: video, in: asset), 20)
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(value: 7, timescale: 4)).image
        XCTAssertEqual(frame.width, 64)
    }

    func testOtherCodecs_areRefusedAndLeaveNoFile() async throws {
        var stream = TotusTestTransportStream()
        stream.addTables(streams: [(0x1B, 0x100), (0x03, 0x101)])
        let output = directory.appendingPathComponent("out.mp4")

        do {
            _ = try await remux([(stream.data, false)])
            XCTFail("MP3 audio cannot go in the MP4")
        } catch {
            XCTAssertEqual(error as? TotusTSRemuxer.Error, .unsupportedStream("stream type 0x3"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testSegmentsWithoutMedia_areRefused() async throws {
        do {
            _ = try await remux([(Data(repeating: 0, count: 188), false)])
            XCTFail("Not a transport stream")
        } catch {
            XCTAssertEqual(error as? TotusTSDemuxer.Error, .notTransportStream)
        }
        do {
            var stream = TotusTestTransportStream()
            stream.addTables(streams: [(0x1B, 0x100)])
            _ = try await remux([(stream.data, false)])
            XCTFail("No samples")
        } catch {
            XCTAssertEqual(error as? TotusTSRemuxer.Error, .noMedia)
        }
    }

    func testElementaryStreamDescriptor_wrapsTheAudioSpecificConfig() {
        let configuration = TotusAACConfiguration(objectType: 2, frequencyIndex: 7, channelConfiguration: 1)

        let descriptor = TotusMP4Formats.elementaryStreamDescriptor(configuration.audioSpecificConfig)

        let decoderConfig: [UInt8] = [0x04, 0x11, 0x40, 0x15] + [UInt8](repeating: 0, count: 11)
        XCTAssertEqual([UInt8](descriptor),
                       [0x03, 0x19, 0x00, 0x00, 0x00] + decoderConfig + [0x05, 0x02, 0x13, 0x88, 0x06, 0x01, 0x02])
    }

    // MARK: - Helpers

    private func remux(_ segments: [(data: Data, isDiscontinuity: Bool)]) async throws -> URL {
        var inputs: [TotusTSRemuxer.Segment] = []
        for (index, segment) in segments.enumerated() {
            let file = directory.appendingPathComponent("segment-\(index).ts")
            try segment.data.write(to: file)
            inputs.append(TotusTSRemuxer.Segment(file: file, isDiscontinuity: segment.isDiscontinuity))
        }
        let output = directory.appendingPathComponent("out.mp4")
        try await TotusTSRemuxer.remux(inputs, into: output)
        return output
    }

    private func onlyTrack(of asset: AVURLAsset, type: AVMediaType) async throws -> AVAssetTrack {
        let tracks = try await asset.loadTracks(withMediaType: type)
        XCTAssertEqual(tracks.count, 1, "\(type.rawValue) tracks")
        return try XCTUnwrap(tracks.first)
    }

    /// How many samples the track reads as, as it is or decoded to `format`.
    private func samples(of track: AVAssetTrack,
                         in asset: AVURLAsset,
                         decodedTo format: AudioFormatID? = nil) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any]? = format.map { [AVFormatIDKey: $0] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        XCTAssertTrue(reader.startReading(), String(describing: reader.error))
        var count = 0
        while let buffer = output.copyNextSampleBuffer() {
            count += CMSampleBufferGetNumSamples(buffer)
        }
        XCTAssertEqual(reader.status, .completed, String(describing: reader.error))
        return count
    }
}
