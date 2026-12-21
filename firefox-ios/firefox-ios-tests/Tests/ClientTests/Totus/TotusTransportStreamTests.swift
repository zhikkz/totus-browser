// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusTransportStreamTests: XCTestCase {
    private typealias Stream = TotusTestTransportStream

    private let videoPID: UInt16 = 0x100
    private let audioPID: UInt16 = 0x101
    private let sps: [UInt8] = [0x67, 0x42, 0xC0, 0x1E, 0xD9]
    private let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]
    private let idr: [UInt8] = [0x65, 0x88, 0x84, 0x00, 0x21]
    private let slice: [UInt8] = [0x41, 0x9A, 0x02, 0x03]

    func testH264AndAAC_becomeSamplesWithLengthsAndWithoutHeaders() throws {
        var stream = Stream()
        stream.addTables(streams: [(0x1B, videoPID), (0x0F, audioPID)])
        stream.addPES(pid: videoPID,
                      streamID: 0xE0,
                      payload: Stream.annexB([[0x09, 0xF0], sps, pps, idr]) + [0x00, 0x00],
                      presentationTime: 903_000,
                      decodeTime: 900_000)
        stream.addPES(pid: audioPID,
                      streamID: 0xC0,
                      payload: Stream.adts([1, 2, 3]) + Stream.adts([4, 5]),
                      presentationTime: 900_000)
        stream.addPES(pid: videoPID, streamID: 0xE0, payload: Stream.annexB([slice]), presentationTime: 906_000)
        var demuxer = TotusTSDemuxer()

        let samples = try demuxer.feed(stream.data) + demuxer.finish()

        XCTAssertEqual(demuxer.streams, [.init(pid: videoPID, codec: .h264), .init(pid: audioPID, codec: .aac)])
        XCTAssertEqual(demuxer.parameterSets, [Data(sps), Data(pps)])
        XCTAssertEqual(demuxer.audioConfiguration,
                       TotusAACConfiguration(objectType: 2, frequencyIndex: 4, channelConfiguration: 2))
        let video = samples.filter { $0.pid == videoPID }
        XCTAssertEqual(video.map(\.data), [Data([0, 0, 0, 5] + idr), Data([0, 0, 0, 4] + slice)])
        XCTAssertEqual(video.map(\.isSync), [true, false])
        XCTAssertEqual(video.map(\.presentationTime), [903_000, 906_000])
        XCTAssertEqual(video.map(\.decodeTime), [900_000, 906_000])
        let audio = samples.filter { $0.pid == audioPID }
        XCTAssertEqual(audio.map(\.data), [Data([1, 2, 3]), Data([4, 5])])
        XCTAssertEqual(audio.map(\.presentationTime), [900_000, 900_000 + 1024 * 90_000 / 44_100])
    }

    func testAPESLongerThanOnePacket_isPutBackTogether() throws {
        let long = [UInt8](repeating: 0x5A, count: 1_000)
        var stream = Stream()
        stream.addTables(streams: [(0x1B, videoPID)])
        stream.addPES(pid: videoPID, streamID: 0xE0, payload: Stream.annexB([sps, pps, [0x65] + long]), presentationTime: 0)
        var demuxer = TotusTSDemuxer()

        let samples = try demuxer.feed(stream.data) + demuxer.finish()

        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples.first?.data, Data([0, 0, 0x03, 0xE9, 0x65] + long))
    }

    func testSegments_carryTheLastSampleAndTheTimeAcrossThe33BitWrap() throws {
        let nearWrap: Int64 = (1 << 33) - 3_000
        var first = Stream()
        first.addTables(streams: [(0x1B, videoPID)])
        first.addPES(pid: videoPID, streamID: 0xE0, payload: Stream.annexB([sps, pps, idr]), presentationTime: nearWrap)
        var second = Stream()
        second.addTables(streams: [(0x1B, videoPID)])
        second.addPES(pid: videoPID, streamID: 0xE0, payload: Stream.annexB([slice]), presentationTime: 0)
        var demuxer = TotusTSDemuxer()

        let fromFirst = try demuxer.feed(first.data)
        let fromSecond = try demuxer.feed(second.data)
        let rest = demuxer.finish()

        XCTAssertEqual(fromFirst, [])
        XCTAssertEqual(fromSecond.map(\.presentationTime), [nearWrap])
        XCTAssertEqual(rest.map(\.presentationTime), [1 << 33])
    }

    func testHEVC_keepsItsParameterSetsAndMarksIRAPPicturesAsSync() throws {
        let vps: [UInt8] = [0x40, 0x01, 0x0C]
        let hevcSPS: [UInt8] = [0x42, 0x01, 0x01]
        let hevcPPS: [UInt8] = [0x44, 0x01, 0xC1]
        let idrPicture: [UInt8] = [0x26, 0x01, 0xAF]
        let trailing: [UInt8] = [0x02, 0x01, 0xD0]
        var stream = Stream()
        stream.addTables(streams: [(0x24, videoPID)])
        let first = Stream.annexB([[0x46, 0x01, 0x50], vps, hevcSPS, hevcPPS, idrPicture])
        stream.addPES(pid: videoPID, streamID: 0xE0, payload: first, presentationTime: 0)
        stream.addPES(pid: videoPID, streamID: 0xE0, payload: Stream.annexB([trailing]), presentationTime: 3_000)
        var demuxer = TotusTSDemuxer()

        let samples = try demuxer.feed(stream.data) + demuxer.finish()

        XCTAssertEqual(demuxer.streams, [.init(pid: videoPID, codec: .hevc)])
        XCTAssertEqual(demuxer.parameterSets, [Data(vps), Data(hevcSPS), Data(hevcPPS)])
        XCTAssertEqual(samples.map(\.data), [Data([0, 0, 0, 3] + idrPicture), Data([0, 0, 0, 3] + trailing)])
        XCTAssertEqual(samples.map(\.isSync), [true, false])
    }

    func testOtherAudio_isListedWithoutSamples() throws {
        var stream = Stream()
        stream.addTables(streams: [(0x1B, videoPID), (0x81, audioPID), (0x15, 0x102)])
        stream.addPES(pid: audioPID, streamID: 0xBD, payload: [0x0B, 0x77, 0x01], presentationTime: 0)
        var demuxer = TotusTSDemuxer()

        let samples = try demuxer.feed(stream.data) + demuxer.finish()

        XCTAssertEqual(demuxer.streams, [.init(pid: videoPID, codec: .h264), .init(pid: audioPID, codec: .other(0x81))])
        XCTAssertEqual(samples, [])
        XCTAssertEqual(demuxer.parameterSets, [])
    }

    func testDataThatIsNotATransportStream_isRefused() {
        var demuxer = TotusTSDemuxer()
        XCTAssertThrowsError(try demuxer.feed(Data(repeating: 0, count: 188))) { error in
            XCTAssertEqual(error as? TotusTSDemuxer.Error, .notTransportStream)
        }
        XCTAssertThrowsError(try demuxer.feed(Data([0x47, 0x40]))) { error in
            XCTAssertEqual(error as? TotusTSDemuxer.Error, .notTransportStream)
        }
    }

    func testNALUnits_splitOnThreeAndFourByteStartCodes() {
        let bytes: [UInt8] = [0, 0, 1, 0x67, 0x42, 0, 0, 0, 1, 0x68, 0xCE, 0, 0, 1, 0x65, 0x88, 0x00]
        XCTAssertEqual(TotusTSDemuxer.nalUnits(bytes[...]).map(Array.init), [[0x67, 0x42], [0x68, 0xCE], [0x65, 0x88]])
    }

    func testAudioSpecificConfig() {
        XCTAssertEqual(TotusAACConfiguration(objectType: 2, frequencyIndex: 4, channelConfiguration: 2).audioSpecificConfig,
                       Data([0x12, 0x10]))
        XCTAssertEqual(TotusAACConfiguration(objectType: 2, frequencyIndex: 3, channelConfiguration: 1).audioSpecificConfig,
                       Data([0x11, 0x88]))
        XCTAssertNil(TotusAACConfiguration(objectType: 2, frequencyIndex: 13, channelConfiguration: 2).sampleRate)
    }
}
