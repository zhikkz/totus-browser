// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// An AAC stream's format, from its ADTS headers.
struct TotusAACConfiguration: Equatable, Sendable {
    static let sampleRates = [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000,
                              7_350]

    /// 2 is AAC LC.
    let objectType: Int
    let frequencyIndex: Int
    let channelConfiguration: Int

    var sampleRate: Int? {
        Self.sampleRates.indices.contains(frequencyIndex) ? Self.sampleRates[frequencyIndex] : nil
    }

    /// The two-byte AudioSpecificConfig (ISO/IEC 14496-3) an MP4 keeps for the stream.
    var audioSpecificConfig: Data {
        let value = (objectType << 11) | (frequencyIndex << 7) | (channelConfiguration << 3)
        return Data([UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
}

/// Reads MPEG transport stream segments (ISO/IEC 13818-1) for D40: finds the first program's streams in the PAT and
/// PMT, puts PES packets back together, and splits them into samples an MP4 can hold: H.264 and HEVC access units with
/// 4-byte lengths instead of start codes, without parameter sets or access unit delimiters, and AAC frames without
/// their ADTS headers. Feed it the segments in order; timestamps carry on across them and past the 33-bit wrap.
struct TotusTSDemuxer {
    enum Codec: Equatable, Sendable {
        case h264
        case hevc
        case aac
        /// Audio or video Totus does not put in an MP4, such as MP3 (3 and 4) or AC-3 (0x81).
        case other(UInt8)
    }

    struct Stream: Equatable, Sendable {
        let pid: UInt16
        let codec: Codec
    }

    struct Sample: Equatable, Sendable {
        let pid: UInt16
        let data: Data
        /// In 90 kHz ticks.
        let presentationTime: Int64
        let decodeTime: Int64
        let isSync: Bool
    }

    enum Error: Swift.Error, Equatable, Sendable {
        /// The data is not 188-byte packets that start with 0x47.
        case notTransportStream
    }

    static let packetSize = 188
    static let clockRate: Int64 = 90_000
    private static let timestampRange: Int64 = 1 << 33
    private static let otherAudioAndVideo: Set<UInt8> = [0x01, 0x02, 0x03, 0x04, 0x10, 0x11, 0x81, 0x87]

    /// The program's audio and video streams, once its PMT was read.
    private(set) var streams: [Stream] = []
    private(set) var audioConfiguration: TotusAACConfiguration?

    private var programMapPID: UInt16?
    private var buffers: [UInt16: [UInt8]] = [:]
    private var lastDecodeTimes: [UInt16: Int64] = [:]
    private var parameterSetsByType: [Int: Data] = [:]

    /// H.264: the SPS and PPS; HEVC: the VPS, SPS and PPS. The first of each the video stream carried, once it carried
    /// them all.
    var parameterSets: [Data] {
        let types: [Int]
        switch streams.first(where: { $0.codec == .h264 || $0.codec == .hevc })?.codec {
        case .h264: types = [7, 8]
        case .hevc: types = [32, 33, 34]
        default: return []
        }
        let sets = types.compactMap { parameterSetsByType[$0] }
        return sets.count == types.count ? sets : []
    }

    /// The samples the segment completes. The last of each stream is held until the next PES starts or `finish`.
    mutating func feed(_ data: Data) throws -> [Sample] {
        let bytes = [UInt8](data)
        guard bytes.count.isMultiple(of: Self.packetSize) else { throw Error.notTransportStream }
        var samples: [Sample] = []
        for start in stride(from: 0, to: bytes.count, by: Self.packetSize) {
            guard bytes[start] == 0x47 else { throw Error.notTransportStream }
            samples += read(bytes[start..<(start + Self.packetSize)])
        }
        return samples
    }

    /// The samples still held, once there is nothing more to feed.
    mutating func finish() -> [Sample] {
        var samples: [Sample] = []
        for stream in streams {
            guard let pending = buffers.removeValue(forKey: stream.pid), !pending.isEmpty else { continue }
            samples += self.samples(fromPES: pending, of: stream)
        }
        return samples
    }

    // MARK: - Packets and tables

    private mutating func read(_ packet: ArraySlice<UInt8>) -> [Sample] {
        let start = packet.startIndex
        let unitStart = packet[start + 1] & 0x40 != 0
        let pid = UInt16(packet[start + 1] & 0x1F) << 8 | UInt16(packet[start + 2])
        let adaptation = (packet[start + 3] >> 4) & 0x03
        var payload = start + 4
        if adaptation & 0x02 != 0 {
            payload += 1 + Int(packet[start + 4])
        }
        guard adaptation & 0x01 != 0, payload < packet.endIndex else { return [] }
        let body = packet[payload..<packet.endIndex]
        if pid == 0 {
            if unitStart { readProgramAssociation(body) }
            return []
        }
        if pid == programMapPID {
            if unitStart { readProgramMap(body) }
            return []
        }
        guard let stream = streams.first(where: { $0.pid == pid }) else { return [] }
        guard unitStart else {
            buffers[pid]?.append(contentsOf: body)
            return []
        }
        let pending = buffers.updateValue(Array(body), forKey: pid) ?? []
        return pending.isEmpty ? [] : samples(fromPES: pending, of: stream)
    }

    /// The section a PSI packet's payload starts, without its CRC: from `table_id` to the end of its entries.
    private static func section(_ body: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        guard let pointer = body.first else { return nil }
        let start = body.startIndex + 1 + Int(pointer)
        guard start + 3 <= body.endIndex else { return nil }
        let length = Int(body[start + 1] & 0x0F) << 8 | Int(body[start + 2])
        let end = start + 3 + length - 4
        guard length >= 9, end <= body.endIndex else { return nil }
        return body[start..<end]
    }

    private mutating func readProgramAssociation(_ body: ArraySlice<UInt8>) {
        guard let section = Self.section(body), section[section.startIndex] == 0x00 else { return }
        for entry in stride(from: section.startIndex + 8, to: section.endIndex - 3, by: 4) {
            let program = UInt16(section[entry]) << 8 | UInt16(section[entry + 1])
            guard program != 0 else { continue }
            programMapPID = UInt16(section[entry + 2] & 0x1F) << 8 | UInt16(section[entry + 3])
            return
        }
    }

    private mutating func readProgramMap(_ body: ArraySlice<UInt8>) {
        guard let section = Self.section(body), section[section.startIndex] == 0x02 else { return }
        let start = section.startIndex
        guard start + 12 <= section.endIndex else { return }
        let programInfoLength = Int(section[start + 10] & 0x0F) << 8 | Int(section[start + 11])
        var entry = start + 12 + programInfoLength
        var found: [Stream] = []
        while entry + 5 <= section.endIndex {
            let type = section[entry]
            let pid = UInt16(section[entry + 1] & 0x1F) << 8 | UInt16(section[entry + 2])
            let infoLength = Int(section[entry + 3] & 0x0F) << 8 | Int(section[entry + 4])
            if let codec = Self.codec(ofStreamType: type) {
                found.append(Stream(pid: pid, codec: codec))
            }
            entry += 5 + infoLength
        }
        guard found != streams else { return }
        streams = found
    }

    private static func codec(ofStreamType type: UInt8) -> Codec? {
        switch type {
        case 0x1B: return .h264
        case 0x24: return .hevc
        case 0x0F: return .aac
        default: return otherAudioAndVideo.contains(type) ? .other(type) : nil
        }
    }

    // MARK: - PES

    private mutating func samples(fromPES bytes: [UInt8], of stream: Stream) -> [Sample] {
        guard bytes.count >= 9, bytes[0] == 0, bytes[1] == 0, bytes[2] == 1 else { return [] }
        let packetLength = Int(bytes[4]) << 8 | Int(bytes[5])
        let flags = bytes[7] >> 6
        let headerEnd = 9 + Int(bytes[8])
        let end = packetLength > 0 ? min(bytes.count, 6 + packetLength) : bytes.count
        guard flags & 0x02 != 0, headerEnd <= end, headerEnd >= 14 else { return [] }
        let rawPresentation = Self.timestamp(bytes, at: 9)
        let rawDecode = flags == 0x03 && headerEnd >= 19 ? Self.timestamp(bytes, at: 14) : rawPresentation
        let decode = unwrap(rawDecode, pid: stream.pid)
        let presentation = decode + Self.wrappedDifference(rawPresentation, rawDecode)
        lastDecodeTimes[stream.pid] = decode
        let payload = bytes[headerEnd..<end]
        switch stream.codec {
        case .h264, .hevc:
            return accessUnit(payload, of: stream, presentation: presentation, decode: decode).map { [$0] } ?? []
        case .aac:
            return aacFrames(payload, pid: stream.pid, presentation: presentation)
        case .other:
            return []
        }
    }

    private static func timestamp(_ bytes: [UInt8], at offset: Int) -> Int64 {
        Int64(bytes[offset] >> 1 & 0x07) << 30
            | Int64(bytes[offset + 1]) << 22
            | Int64(bytes[offset + 2] >> 1) << 15
            | Int64(bytes[offset + 3]) << 7
            | Int64(bytes[offset + 4] >> 1)
    }

    /// `raw`, a 33-bit timestamp, as the value nearest the stream's previous one.
    private func unwrap(_ raw: Int64, pid: UInt16) -> Int64 {
        guard let last = lastDecodeTimes[pid] else { return raw }
        return last + Self.wrappedDifference(raw, last % Self.timestampRange)
    }

    /// `a - b` for 33-bit timestamps, taking the shorter way around.
    private static func wrappedDifference(_ a: Int64, _ b: Int64) -> Int64 {
        var difference = (a - b) % timestampRange
        if difference > timestampRange / 2 {
            difference -= timestampRange
        } else if difference < -timestampRange / 2 {
            difference += timestampRange
        }
        return difference
    }

    // MARK: - Video

    private mutating func accessUnit(_ payload: ArraySlice<UInt8>,
                                     of stream: Stream,
                                     presentation: Int64,
                                     decode: Int64) -> Sample? {
        var data = Data()
        var isSync = false
        for unit in Self.nalUnits(payload) {
            let type = stream.codec == .h264 ? Int(unit[unit.startIndex] & 0x1F) : Int(unit[unit.startIndex] >> 1 & 0x3F)
            switch (stream.codec, type) {
            case (.h264, 9), (.hevc, 35):
                continue
            case (.h264, 7), (.h264, 8), (.hevc, 32), (.hevc, 33), (.hevc, 34):
                if parameterSetsByType[type] == nil {
                    parameterSetsByType[type] = Data(unit)
                }
                continue
            case (.h264, 5), (.hevc, 16...21):
                isSync = true
            default:
                break
            }
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(contentsOf: unit)
        }
        guard !data.isEmpty else { return nil }
        return Sample(pid: stream.pid, data: data, presentationTime: presentation, decodeTime: decode, isSync: isSync)
    }

    /// The NAL units between Annex B start codes, without the zero bytes that pad them.
    static func nalUnits(_ bytes: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
        var starts: [Int] = []
        var index = bytes.startIndex
        while index + 2 < bytes.endIndex {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                starts.append(index + 3)
                index += 3
            } else {
                index += 1
            }
        }
        var units: [ArraySlice<UInt8>] = []
        for (number, start) in starts.enumerated() {
            var end = number + 1 < starts.count ? starts[number + 1] - 3 : bytes.endIndex
            while end > start, bytes[end - 1] == 0 {
                end -= 1
            }
            if end > start {
                units.append(bytes[start..<end])
            }
        }
        return units
    }

    // MARK: - Audio

    private mutating func aacFrames(_ payload: ArraySlice<UInt8>, pid: UInt16, presentation: Int64) -> [Sample] {
        var samples: [Sample] = []
        var offset = payload.startIndex
        while offset + 7 <= payload.endIndex, payload[offset] == 0xFF, payload[offset + 1] & 0xF0 == 0xF0 {
            let headerLength = payload[offset + 1] & 0x01 == 1 ? 7 : 9
            let frameLength = Int(payload[offset + 3] & 0x03) << 11
                | Int(payload[offset + 4]) << 3
                | Int(payload[offset + 5] >> 5)
            guard frameLength > headerLength, offset + frameLength <= payload.endIndex else { break }
            let configuration = TotusAACConfiguration(
                objectType: Int(payload[offset + 2] >> 6) + 1,
                frequencyIndex: Int(payload[offset + 2] >> 2 & 0x0F),
                channelConfiguration: Int(payload[offset + 2] & 0x01) << 2 | Int(payload[offset + 3] >> 6)
            )
            if audioConfiguration == nil {
                audioConfiguration = configuration
            }
            guard let sampleRate = configuration.sampleRate else { break }
            let time = presentation + Int64(samples.count) * 1024 * Self.clockRate / Int64(sampleRate)
            samples.append(Sample(pid: pid,
                                  data: Data(payload[(offset + headerLength)..<(offset + frameLength)]),
                                  presentationTime: time,
                                  decodeTime: time,
                                  isSync: true))
            offset += frameLength
        }
        return samples
    }
}
