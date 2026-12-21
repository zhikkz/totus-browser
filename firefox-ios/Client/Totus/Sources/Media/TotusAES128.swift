// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CommonCrypto
import Foundation

/// Decrypts standard HLS AES-128 segments: AES-128-CBC with PKCS7 padding over the whole segment.
enum TotusAES128 {
    enum Error: Swift.Error, Equatable, Sendable {
        /// The key or the IV is not 16 bytes long.
        case invalidKeyOrIV
        /// The `CCCryptorStatus` CommonCrypto returned.
        case failed(Int32)
    }

    /// Uses the IV of `segmentKey`, or the one derived from the segment's media sequence number.
    static func decrypt(_ data: Data, key: Data, segmentKey: TotusSegmentKey, sequence: Int) throws -> Data {
        try decrypt(data, key: key, iv: segmentKey.initializationVector(forSequence: sequence))
    }

    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        let blockSize = Int(kCCBlockSizeAES128)
        guard key.count == Int(kCCKeySizeAES128), iv.count == blockSize else {
            throw Error.invalidKeyOrIV
        }
        guard !data.isEmpty else {
            throw Error.failed(Int32(kCCParamError))
        }
        var output = Data(count: data.count + blockSize)
        let outputCapacity = output.count
        var outputLength = 0
        let status = output.withUnsafeMutableBytes { (outputBytes: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (dataBytes: UnsafeRawBufferPointer) in
                key.withUnsafeBytes { (keyBytes: UnsafeRawBufferPointer) in
                    iv.withUnsafeBytes { (ivBytes: UnsafeRawBufferPointer) in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            keyBytes.count,
                            ivBytes.baseAddress,
                            dataBytes.baseAddress,
                            dataBytes.count,
                            outputBytes.baseAddress,
                            outputCapacity,
                            &outputLength
                        )
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else {
            throw Error.failed(status)
        }
        return output.prefix(outputLength)
    }
}
