// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Finds the ZIP archive in an extension package: a `.zip` or `.xpi` file is one, and a Chrome `.crx` file (version
/// 2 or 3) is one behind a header. The CRX signature is not checked; the package comes over HTTPS from its store.
enum TotusExtensionPackage {
    enum Error: Swift.Error, Equatable, Sendable {
        case notAPackage
        case unsupportedCRXVersion(UInt32)
        case truncated
    }

    private static let crxMagic: [UInt8] = Array("Cr24".utf8)
    private static let zipLocalFileMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    private static let zipEmptyArchiveMagic: [UInt8] = [0x50, 0x4B, 0x05, 0x06]

    static func zipArchive(from data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard hasPrefix(crxMagic, in: bytes, at: 0) else {
            guard isZip(bytes, at: 0) else { throw Error.notAPackage }
            return Data(bytes)
        }
        let version = try readUInt32(bytes, at: 4)
        let zipStart: Int
        switch version {
        case 2:
            let publicKeyLength = try readUInt32(bytes, at: 8)
            let signatureLength = try readUInt32(bytes, at: 12)
            zipStart = 16 + Int(publicKeyLength) + Int(signatureLength)
        case 3:
            zipStart = 12 + Int(try readUInt32(bytes, at: 8))
        default:
            throw Error.unsupportedCRXVersion(version)
        }
        guard zipStart < bytes.count else { throw Error.truncated }
        guard isZip(bytes, at: zipStart) else { throw Error.notAPackage }
        return Data(bytes[zipStart...])
    }

    private static func isZip(_ bytes: [UInt8], at offset: Int) -> Bool {
        hasPrefix(zipLocalFileMagic, in: bytes, at: offset) || hasPrefix(zipEmptyArchiveMagic, in: bytes, at: offset)
    }

    private static func hasPrefix(_ prefix: [UInt8], in bytes: [UInt8], at offset: Int) -> Bool {
        guard offset >= 0, bytes.count - offset >= prefix.count else { return false }
        return Array(bytes[offset..<offset + prefix.count]) == prefix
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) throws -> UInt32 {
        guard bytes.count - offset >= 4 else { throw Error.truncated }
        return (0..<4).reduce(UInt32(0)) { value, index in
            value | UInt32(bytes[offset + index]) << (8 * UInt32(index))
        }
    }
}
