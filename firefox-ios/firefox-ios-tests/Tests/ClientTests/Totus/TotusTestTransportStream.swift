// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Writes MPEG transport stream packets for tests: a PAT, a PMT and PES packets split over 188-byte packets, the last
/// padded with adaptation field stuffing.
struct TotusTestTransportStream {
    static let pmtPID: UInt16 = 0x1000

    private var continuity: [UInt16: UInt8] = [:]
    private(set) var data = Data()

    mutating func addTables(streams: [(type: UInt8, pid: UInt16)]) {
        var pat: [UInt8] = [0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00]
        pat += [0x00, 0x01, 0xE0 | UInt8(Self.pmtPID >> 8), UInt8(Self.pmtPID & 0xFF)]
        pat += [0, 0, 0, 0]
        addSection(pat, pid: 0)

        var entries: [UInt8] = []
        for stream in streams {
            entries += [stream.type, 0xE0 | UInt8(stream.pid >> 8), UInt8(stream.pid & 0xFF), 0xF0, 0x00]
        }
        let length = 9 + entries.count + 4
        let pcr = streams.first?.pid ?? 0x1FFF
        var pmt: [UInt8] = [0x02, 0xB0 | UInt8(length >> 8), UInt8(length & 0xFF), 0x00, 0x01, 0xC1, 0x00, 0x00]
        pmt += [0xE0 | UInt8(pcr >> 8), UInt8(pcr & 0xFF), 0xF0, 0x00]
        pmt += entries + [0, 0, 0, 0]
        addSection(pmt, pid: Self.pmtPID)
    }

    /// A PES packet with `payload`; `decodeTime` is written only when it differs from `presentationTime`.
    mutating func addPES(pid: UInt16,
                         streamID: UInt8,
                         payload: [UInt8],
                         presentationTime: Int64,
                         decodeTime: Int64? = nil) {
        var header: [UInt8] = [0x00, 0x00, 0x01, streamID, 0x00, 0x00, 0x80]
        if let decodeTime, decodeTime != presentationTime {
            header += [0xC0, 10] + Self.timestamp(presentationTime, prefix: 0x3) + Self.timestamp(decodeTime, prefix: 0x1)
        } else {
            header += [0x80, 5] + Self.timestamp(presentationTime, prefix: 0x2)
        }
        let pes = header + payload
        if streamID != 0xE0 {
            let length = pes.count - 6
            var withLength = pes
            withLength[4] = UInt8(length >> 8)
            withLength[5] = UInt8(length & 0xFF)
            addPayload(withLength, pid: pid)
        } else {
            addPayload(pes, pid: pid)
        }
    }

    static func annexB(_ units: [[UInt8]]) -> [UInt8] {
        units.flatMap { [0, 0, 0, 1] + $0 }
    }

    static func adts(_ frame: [UInt8], frequencyIndex: UInt8 = 4, channels: UInt8 = 2) -> [UInt8] {
        let length = frame.count + 7
        return [
            0xFF, 0xF1,
            (1 << 6) | (frequencyIndex << 2) | (channels >> 2),
            ((channels & 0x03) << 6) | UInt8((length >> 11) & 0x03),
            UInt8((length >> 3) & 0xFF),
            UInt8((length & 0x07) << 5) | 0x1F,
            0xFC,
        ] + frame
    }

    private static func timestamp(_ time: Int64, prefix: UInt8) -> [UInt8] {
        let value = time & ((1 << 33) - 1)
        return [
            (prefix << 4) | UInt8((value >> 29) & 0x0E) | 1,
            UInt8((value >> 22) & 0xFF),
            UInt8((value >> 14) & 0xFE) | 1,
            UInt8((value >> 7) & 0xFF),
            UInt8((value << 1) & 0xFE) | 1,
        ]
    }

    private mutating func addSection(_ section: [UInt8], pid: UInt16) {
        addPayload([0x00] + section, pid: pid)
    }

    private mutating func addPayload(_ payload: [UInt8], pid: UInt16) {
        var offset = 0
        var first = true
        while offset < payload.count {
            let chunk = Array(payload[offset..<min(payload.count, offset + 184)])
            var packet: [UInt8] = [0x47, (first ? 0x40 : 0x00) | UInt8(pid >> 8), UInt8(pid & 0xFF)]
            let counter = continuity[pid, default: 0]
            continuity[pid] = (counter + 1) & 0x0F
            if chunk.count < 184 {
                let adaptationLength = 183 - chunk.count
                packet.append(0x30 | counter)
                packet.append(UInt8(adaptationLength))
                if adaptationLength > 0 {
                    packet.append(0x00)
                    packet += [UInt8](repeating: 0xFF, count: adaptationLength - 1)
                }
            } else {
                packet.append(0x10 | counter)
            }
            packet += chunk
            data.append(contentsOf: packet)
            offset += chunk.count
            first = false
        }
    }
}
