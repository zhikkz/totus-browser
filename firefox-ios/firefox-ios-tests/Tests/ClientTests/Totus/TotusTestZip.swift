// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Compression
import Foundation

@testable import Client

/// Writes ZIP archives, including damaged ones.
struct TotusTestZip {
    struct File {
        var path: String
        var contents: Data
        var method: UInt16 = TotusZipArchive.Method.stored
        var flags: UInt16 = 0
        var externalAttributes: UInt32 = 0o100644 << 16
        var crc: UInt32?
        var declaredSize: Int?
        var localPath: String?
    }

    var files: [File]
    var prefix = Data()
    var comment = Data()
    var entryCount: UInt16?

    /// Stored files, by path.
    init(files: [String: String]) {
        self.files = files.keys.sorted().map { File(path: $0, contents: Data((files[$0] ?? "").utf8)) }
    }

    init(files: [File]) {
        self.files = files
    }

    func build() -> Data {
        var local = Data()
        var central = Data()
        for file in files {
            let stored = file.method == TotusZipArchive.Method.deflate ? Self.deflate(file.contents) : file.contents
            let crc = file.crc ?? TotusCRC32.checksum(file.contents)
            let size = UInt32(file.declaredSize ?? file.contents.count)
            let offset = UInt32(local.count)
            let name = Data(file.path.utf8)
            let localName = Data((file.localPath ?? file.path).utf8)

            local.appendAll(le32(0x04034B50), le16(20), le16(file.flags), le16(file.method), le16(0), le16(0))
            local.appendAll(le32(crc), le32(UInt32(stored.count)), le32(size))
            local.appendAll(le16(UInt16(localName.count)), le16(0), localName, stored)

            central.appendAll(le32(0x02014B50), le16(0x031E), le16(20), le16(file.flags), le16(file.method))
            central.appendAll(le16(0), le16(0), le32(crc), le32(UInt32(stored.count)), le32(size))
            central.appendAll(le16(UInt16(name.count)), le16(0), le16(0), le16(0), le16(0))
            central.appendAll(le32(file.externalAttributes), le32(offset), name)
        }
        let count = entryCount ?? UInt16(files.count)
        var data = prefix
        data.appendAll(local, central)
        data.appendAll(le32(0x06054B50), le16(0), le16(0), le16(count), le16(count))
        data.appendAll(le32(UInt32(central.count)), le32(UInt32(local.count)), le16(UInt16(comment.count)), comment)
        return data
    }

    private static func deflate(_ data: Data) -> Data {
        let source = [UInt8](data)
        var destination = [UInt8](repeating: 0, count: source.count + 1024)
        let written = destination.withUnsafeMutableBufferPointer { output in
            source.withUnsafeBufferPointer { input in
                compression_encode_buffer(output.baseAddress!,
                                          output.count,
                                          input.baseAddress!,
                                          input.count,
                                          nil,
                                          COMPRESSION_ZLIB)
            }
        }
        return Data(destination.prefix(written))
    }

    private func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    private func le32(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) })
    }
}

private extension Data {
    mutating func appendAll(_ parts: Data...) {
        parts.forEach { append($0) }
    }
}
