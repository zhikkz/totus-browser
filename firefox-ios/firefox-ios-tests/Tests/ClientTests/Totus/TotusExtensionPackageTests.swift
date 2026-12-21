// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusExtensionPackageTests: XCTestCase {
    private let zip: [UInt8] = [0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00, 0xAA, 0xBB]

    func testZipArchive_ofAZipOrXPI_isTheWholeFile() throws {
        XCTAssertEqual(try TotusExtensionPackage.zipArchive(from: Data(zip)), Data(zip))
    }

    func testZipArchive_ofAnEmptyZip_isTheWholeFile() throws {
        let empty: [UInt8] = [0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18)
        XCTAssertEqual(try TotusExtensionPackage.zipArchive(from: Data(empty)), Data(empty))
    }

    func testZipArchive_ofACRX3_skipsItsHeader() throws {
        let header: [UInt8] = [0x12, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05]
        let crx = Array("Cr24".utf8) + littleEndian(3) + littleEndian(UInt32(header.count)) + header + zip
        XCTAssertEqual(try TotusExtensionPackage.zipArchive(from: Data(crx)), Data(zip))
    }

    func testZipArchive_ofACRX2_skipsItsKeyAndSignature() throws {
        let key: [UInt8] = [1, 2, 3]
        let signature: [UInt8] = [4, 5, 6, 7, 8]
        let crx = Array("Cr24".utf8) + littleEndian(2) + littleEndian(UInt32(key.count))
            + littleEndian(UInt32(signature.count)) + key + signature + zip
        XCTAssertEqual(try TotusExtensionPackage.zipArchive(from: Data(crx)), Data(zip))
    }

    func testZipArchive_ofASlice_readsFromTheSlicesStart() throws {
        let crx = Array("Cr24".utf8) + littleEndian(3) + littleEndian(0) + zip
        let padded = Data([0xFF, 0xFF] + crx)
        XCTAssertEqual(try TotusExtensionPackage.zipArchive(from: padded.dropFirst(2)), Data(zip))
    }

    func testZipArchive_ofAnUnknownCRXVersion_throws() {
        let crx = Array("Cr24".utf8) + littleEndian(4) + littleEndian(0) + zip
        XCTAssertThrowsError(try TotusExtensionPackage.zipArchive(from: Data(crx))) { error in
            XCTAssertEqual(error as? TotusExtensionPackage.Error, .unsupportedCRXVersion(4))
        }
    }

    func testZipArchive_withAHeaderLongerThanTheFile_throwsTruncated() {
        let crx = Array("Cr24".utf8) + littleEndian(3) + littleEndian(UInt32.max) + zip
        XCTAssertThrowsError(try TotusExtensionPackage.zipArchive(from: Data(crx))) { error in
            XCTAssertEqual(error as? TotusExtensionPackage.Error, .truncated)
        }
    }

    func testZipArchive_withACutHeader_throwsTruncated() {
        let crx = Array("Cr24".utf8) + [0x03, 0x00]
        XCTAssertThrowsError(try TotusExtensionPackage.zipArchive(from: Data(crx))) { error in
            XCTAssertEqual(error as? TotusExtensionPackage.Error, .truncated)
        }
    }

    func testZipArchive_withoutAZipAfterTheHeader_throwsNotAPackage() {
        let crx = Array("Cr24".utf8) + littleEndian(3) + littleEndian(0) + Array("<html>".utf8)
        XCTAssertThrowsError(try TotusExtensionPackage.zipArchive(from: Data(crx))) { error in
            XCTAssertEqual(error as? TotusExtensionPackage.Error, .notAPackage)
        }
    }

    func testZipArchive_ofSomethingElse_throwsNotAPackage() {
        for data in [Data(), Data("<!DOCTYPE html>".utf8), Data([0x50, 0x4B])] {
            XCTAssertThrowsError(try TotusExtensionPackage.zipArchive(from: data)) { error in
                XCTAssertEqual(error as? TotusExtensionPackage.Error, .notAPackage)
            }
        }
    }

    private func littleEndian(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }
    }
}
