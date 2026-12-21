// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusMP4ProtectionTests: XCTestCase {
    func testMarker_noneInAClearInitializationSectionOrFragment() {
        let clear = TotusTestBoxes.box("ftyp", payload: Data("isom".utf8))
            + TotusTestBoxes.moov(sampleEntry: "avc1")
        let fragment = TotusTestBoxes.box("moof", children: [
            TotusTestBoxes.box("mfhd", payload: Data(count: 8)),
            TotusTestBoxes.box("traf", children: [TotusTestBoxes.box("tfhd", payload: Data(count: 8))]),
        ]) + TotusTestBoxes.box("mdat", payload: Data("pssh encv tenc".utf8))

        XCTAssertNil(TotusMP4Protection.marker(in: clear))
        XCTAssertNil(TotusMP4Protection.marker(in: fragment), "What is inside mdat is media, not boxes")
    }

    func testMarker_aProtectedSampleEntryADRMBoxOrSampleEncryption() {
        let encryptedVideo = TotusTestBoxes.moov(sampleEntry: "encv")
        let drmData = TotusTestBoxes.box("moov", children: [
            TotusTestBoxes.box("mvhd", payload: Data(count: 16)),
            TotusTestBoxes.box("pssh", payload: Data(count: 24)),
        ])
        let sampleEncryption = TotusTestBoxes.box("moof", children: [
            TotusTestBoxes.box("traf", children: [TotusTestBoxes.box("senc", payload: Data(count: 8))]),
        ])

        XCTAssertEqual(TotusMP4Protection.marker(in: encryptedVideo), "encv")
        XCTAssertEqual(TotusMP4Protection.marker(in: drmData), "pssh")
        XCTAssertEqual(TotusMP4Protection.marker(in: sampleEncryption), "senc")
    }

    func testMarker_followsLargeAndOpenEndedSizes() {
        var large = Data([0, 0, 0, 1]) + Data("moov".utf8)
        let child = TotusTestBoxes.box("pssh", payload: Data(count: 4))
        large += TotusTestBoxes.uint64(UInt64(16 + child.count)) + child
        let openEnded = Data([0, 0, 0, 0]) + Data("moov".utf8) + TotusTestBoxes.box("tenc", payload: Data(count: 4))

        XCTAssertEqual(TotusMP4Protection.marker(in: large), "pssh")
        XCTAssertEqual(TotusMP4Protection.marker(in: openEnded), "tenc")
    }

    func testMarker_noneInDataThatIsNotMP4() {
        var transportStream = Data(repeating: 0xFF, count: 188 * 2)
        transportStream[0] = 0x47
        transportStream[188] = 0x47
        let truncated = TotusTestBoxes.box("moov", children: [TotusTestBoxes.box("pssh", payload: Data(count: 4))])
            .dropLast(2)

        XCTAssertNil(TotusMP4Protection.marker(in: transportStream))
        XCTAssertNil(TotusMP4Protection.marker(in: Data(truncated)))
        XCTAssertNil(TotusMP4Protection.marker(in: Data()))
    }
}

/// MP4 boxes for tests.
enum TotusTestBoxes {
    static func box(_ type: String, payload: Data = Data(), children: [Data] = []) -> Data {
        let body = payload + children.reduce(Data(), +)
        return uint32(UInt32(8 + body.count)) + Data(type.utf8) + body
    }

    /// A movie box whose one track has a sample description with one entry of `sampleEntry`.
    static func moov(sampleEntry: String) -> Data {
        let entry = box(sampleEntry, payload: Data(count: 78))
        let stsd = box("stsd", payload: Data(count: 4) + uint32(1), children: [entry])
        return box("moov", children: [
            box("mvhd", payload: Data(count: 16)),
            box("trak", children: [box("mdia", children: [box("minf", children: [box("stbl", children: [stsd])])])]),
        ])
    }

    static func uint32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    static func uint64(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
