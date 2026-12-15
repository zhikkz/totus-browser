// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

/// The vectors come from `openssl enc -aes-128-cbc` (PKCS7 padding).
final class TotusAES128Tests: XCTestCase {
    private let plaintext = Data("Totus HLS segment, 33 bytes long!".utf8)
    private let keyHex = "000102030405060708090a0b0c0d0e0f"
    private let ivHex = "0f0e0d0c0b0a09080706050403020100"
    private let ciphertextHex = "103da3ac29912de5c148c2c4278c6507"
        + "89eccda8b6cf226d0a8bd405f2617067"
        + "9f0cee33c65862eba0d2009f414bfcc2"
    /// Encrypted with the IV of media sequence number 7.
    private let sequence7CiphertextHex = "c1d8d965111569f7484513e98e4b88fa"
        + "df16f4e1f8a9fe6f39d4102b2aa17090"
        + "ca0dac02afb0a9508f8492b1d9f180b9"

    func testDecrypt_withAnExplicitIV_returnsThePlaintext() throws {
        let decrypted = try TotusAES128.decrypt(data(hex: ciphertextHex), key: data(hex: keyHex), iv: data(hex: ivHex))

        XCTAssertEqual(plaintext.count, 33)
        XCTAssertEqual(decrypted, plaintext)
    }

    func testDecrypt_withASegmentKeyWithoutIV_usesTheSequenceNumber() throws {
        let segmentKey = try TotusSegmentKey(url: url("https://cdn.example.com/key.bin"), iv: nil)
        let decrypted = try TotusAES128.decrypt(
            data(hex: sequence7CiphertextHex),
            key: data(hex: keyHex),
            segmentKey: segmentKey,
            sequence: 7
        )

        XCTAssertEqual(decrypted, plaintext)
    }

    func testDecrypt_withASegmentKeyWithAnIV_usesThatIV() throws {
        let segmentKey = try TotusSegmentKey(url: url("https://cdn.example.com/key.bin"), iv: data(hex: ivHex))
        let decrypted = try TotusAES128.decrypt(
            data(hex: ciphertextHex),
            key: data(hex: keyHex),
            segmentKey: segmentKey,
            sequence: 7
        )

        XCTAssertEqual(decrypted, plaintext)
    }

    func testDecrypt_withAKeyOrIVThatIsNot16Bytes_throwsInvalidKeyOrIV() throws {
        let ciphertext = try data(hex: ciphertextHex)
        let key = try data(hex: keyHex)
        let iv = try data(hex: ivHex)
        let invalidPairs = [
            (key: Data(key.prefix(15)), iv: iv),
            (key: key + key, iv: iv),
            (key: Data(), iv: iv),
            (key: key, iv: Data(iv.prefix(8))),
            (key: key, iv: Data()),
        ]

        for pair in invalidPairs {
            XCTAssertThrowsError(try TotusAES128.decrypt(ciphertext, key: pair.key, iv: pair.iv)) { error in
                XCTAssertEqual(error as? TotusAES128.Error, .invalidKeyOrIV)
            }
        }
    }

    func testDecrypt_withTheWrongKey_doesNotReturnThePlaintext() throws {
        let ciphertext = try data(hex: ciphertextHex)
        let wrongKey = try data(hex: "ffeeddccbbaa99887766554433221100")
        let iv = try data(hex: ivHex)

        do {
            let decrypted = try TotusAES128.decrypt(ciphertext, key: wrongKey, iv: iv)
            XCTAssertNotEqual(decrypted, plaintext)
        } catch {
            XCTAssertTrue(error is TotusAES128.Error, "Unexpected error: \(error)")
        }
    }

    func testDecrypt_emptyData_throwsFailed() throws {
        let key = try data(hex: keyHex)
        let iv = try data(hex: ivHex)

        XCTAssertThrowsError(try TotusAES128.decrypt(Data(), key: key, iv: iv)) { error in
            guard let aesError = error as? TotusAES128.Error, case .failed = aesError else {
                XCTFail("Expected failed, got \(error)")
                return
            }
        }
    }

    // MARK: - Helpers

    private func url(_ string: String) throws -> URL {
        try XCTUnwrap(URL(string: string))
    }

    private func data(hex: String) throws -> Data {
        var bytes = Data()
        var remaining = Substring(hex)
        while !remaining.isEmpty {
            let pair = remaining.prefix(2)
            let byte = try XCTUnwrap(UInt8(pair, radix: 16), "Invalid hex: \(pair)")
            bytes.append(byte)
            remaining = remaining.dropFirst(2)
        }
        return bytes
    }
}
