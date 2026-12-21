// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Finds common encryption or DRM in the boxes of an MP4 initialization section or fragment (ISO/IEC 14496-12 and
/// 23001-7), so content that declares it only there, and not in its playlist or manifest, is still protected.
enum TotusMP4Protection {
    /// Boxes that only protected content has: DRM system data, protected sample entries and their scheme, and the
    /// per-sample encryption of a fragment.
    static let markers: Set<String> = ["pssh", "encv", "enca", "encs", "enct", "sinf", "schm", "tenc", "senc"]

    /// Boxes whose payload is more boxes.
    private static let containers: Set<String> = [
        "moov", "trak", "mdia", "minf", "stbl", "mvex", "moof", "traf", "schi", "edts", "dinf",
    ]

    /// The deepest the walk goes; real files nest far less.
    private static let maximumDepth = 12

    /// The type of the first marker box, or nil. Data that is not MP4, such as an MPEG-TS segment, has none.
    static func marker(in data: Data) -> String? {
        let bytes = [UInt8](data)
        return marker(in: bytes, from: 0, to: bytes.count, depth: 0)
    }

    private static func marker(in bytes: [UInt8], from start: Int, to end: Int, depth: Int) -> String? {
        guard depth <= maximumDepth else { return nil }
        var offset = start
        while end - offset >= 8 {
            guard let box = BoxHeader(in: bytes, at: offset, end: end) else { return nil }
            if markers.contains(box.type) {
                return box.type
            }
            if containers.contains(box.type) {
                if let found = marker(in: bytes, from: box.payload, to: box.end, depth: depth + 1) { return found }
            } else if box.type == "stsd", box.end - box.payload >= 8 {
                // A full box with an entry count before its sample entries.
                if let found = marker(in: bytes, from: box.payload + 8, to: box.end, depth: depth + 1) { return found }
            }
            offset = box.end
        }
        return nil
    }
}

/// A box's type, where its payload starts and where it ends.
private struct BoxHeader {
    let type: String
    let payload: Int
    let end: Int

    /// nil when the box's size does not fit between `offset` and `end`.
    init?(in bytes: [UInt8], at offset: Int, end: Int) {
        guard end - offset >= 8 else { return nil }
        let size32 = Self.readUInt(bytes, at: offset, length: 4)
        guard let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .isoLatin1) else { return nil }
        let headerLength: Int
        let size: UInt64
        switch size32 {
        case 0:
            headerLength = 8
            size = UInt64(end - offset)
        case 1:
            guard end - offset >= 16 else { return nil }
            headerLength = 16
            size = Self.readUInt(bytes, at: offset + 8, length: 8)
        default:
            headerLength = 8
            size = size32
        }
        guard size >= UInt64(headerLength), size <= UInt64(end - offset) else { return nil }
        self.type = type
        payload = offset + headerLength
        self.end = offset + Int(size)
    }

    private static func readUInt(_ bytes: [UInt8], at offset: Int, length: Int) -> UInt64 {
        bytes[offset..<(offset + length)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }
}
