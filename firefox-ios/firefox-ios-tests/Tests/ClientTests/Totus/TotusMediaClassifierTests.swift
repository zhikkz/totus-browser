// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusMediaClassifierTests: XCTestCase {
    func testKind_byMIMEType_ignoresParametersAndCase() {
        XCTAssertEqual(kind("https://a.totus.test/watch", "application/vnd.apple.mpegurl"), .hls)
        XCTAssertEqual(kind("https://a.totus.test/watch", "Application/X-MPEGURL; charset=UTF-8"), .hls)
        XCTAssertEqual(kind("https://a.totus.test/watch", "audio/mpegurl"), .hls)
        XCTAssertEqual(kind("https://a.totus.test/watch", "audio/x-mpegurl"), .hls)
        XCTAssertEqual(kind("https://a.totus.test/watch", "application/dash+xml"), .dash)
        for type in ["video/mp4", "video/quicktime", "video/webm", "video/x-m4v", "audio/mp4", " AUDIO/MPEG "] {
            XCTAssertEqual(kind("https://a.totus.test/watch", type), .file, type)
        }
        XCTAssertEqual(kind("https://a.totus.test/watch", #"video/mp4; codecs="avc1.42E01E""#), .file)
    }

    func testKind_byExtension_whenTheTypeSaysNothing() {
        XCTAssertEqual(kind("https://a.totus.test/live/master.m3u8?token=1", nil), .hls)
        XCTAssertEqual(kind("https://a.totus.test/stream.MPD", nil), .dash)
        for name in ["a.mp4", "a.m4v", "a.mov", "a.webm"] {
            XCTAssertEqual(kind("https://a.totus.test/\(name)", nil), .file, name)
        }
        XCTAssertEqual(kind("https://a.totus.test/master.m3u8", "text/plain"), .hls)
        XCTAssertEqual(kind("https://a.totus.test/movie.mp4", "application/octet-stream"), .file)
        XCTAssertEqual(kind("https://a.totus.test/movie.mp4", ""), .file)
    }

    func testKind_typeComesBeforeTheExtension() {
        XCTAssertEqual(kind("https://a.totus.test/stream.mp4", "application/dash+xml"), .dash)
        XCTAssertEqual(kind("https://a.totus.test/playlist.m3u8", "video/mp4"), .file)
    }

    func testKind_segmentsAndEverythingElseAreNothing() {
        XCTAssertNil(kind("https://a.totus.test/segment-1.ts", nil))
        XCTAssertNil(kind("https://a.totus.test/segment-1.m4s", "video/mp4"), "fMP4 segments are served as video/mp4")
        XCTAssertNil(kind("https://a.totus.test/audio-1.aac", "audio/mpeg"))
        XCTAssertNil(kind("https://a.totus.test/subtitles.vtt", nil))
        XCTAssertNil(kind("https://a.totus.test/chunk", "video/MP2T"))
        XCTAssertNil(kind("https://a.totus.test/chunk", "video/iso.segment"))
        XCTAssertNil(kind("https://a.totus.test/song.mp3", nil))
        XCTAssertNil(kind("https://a.totus.test/page.html", "text/html"))
        XCTAssertNil(kind("https://a.totus.test/watch?v=1", nil))
        XCTAssertNil(kind("https://a.totus.test/image", "image/png"))
    }

    func testKind_onlyForHTTPAndHTTPS() {
        XCTAssertEqual(kind("http://a.totus.test/movie.mp4", nil), .file)
        XCTAssertNil(kind("blob:https://a.totus.test/5e0b2a7c-6d0f-4c1e-9b1a-1c2d3e4f5a6b", "video/mp4"))
        XCTAssertNil(kind("data:video/mp4;base64,AAAA", "video/mp4"))
        XCTAssertNil(kind("file:///private/var/movie.mp4", nil))
        XCTAssertNil(kind("ftp://a.totus.test/movie.mp4", nil))
    }

    func testKindOfAMIMEType_aloneNeverByExtensionAndNeverASegment() {
        XCTAssertEqual(TotusMediaClassifier.kind(mimeType: "Video/MP4; codecs=\"avc1\""), .file)
        XCTAssertEqual(TotusMediaClassifier.kind(mimeType: "application/x-mpegURL"), .hls)
        XCTAssertEqual(TotusMediaClassifier.kind(mimeType: "application/dash+xml"), .dash)
        XCTAssertNil(TotusMediaClassifier.kind(mimeType: "video/mp2t"))
        XCTAssertNil(TotusMediaClassifier.kind(mimeType: "text/html"))
        XCTAssertNil(TotusMediaClassifier.kind(mimeType: ""))
    }

    func testEssence_dropsParametersAndSpacesAndLowercases() {
        XCTAssertEqual(TotusMediaClassifier.essence(of: #" Video/MP4 ; codecs="avc1""#), "video/mp4")
        XCTAssertEqual(TotusMediaClassifier.essence(of: "application/dash+xml"), "application/dash+xml")
        XCTAssertEqual(TotusMediaClassifier.essence(of: ";charset=utf-8"), "")
        XCTAssertEqual(TotusMediaClassifier.essence(of: ""), "")
    }

    func testMerged_takesALaterMIMETypeWithItsKindAndKeepsTheMainFrame() throws {
        let url = try XCTUnwrap(URL(string: "https://a.totus.test/stream.mp4"))
        let byPath = TotusMediaCandidate(url: url, kind: .file, mimeType: nil, isFromMainFrame: true)
        let byType = TotusMediaCandidate(url: url, kind: .dash, mimeType: "application/dash+xml", isFromMainFrame: false)

        XCTAssertEqual(byPath.merged(with: byType),
                       TotusMediaCandidate(url: url, kind: .dash, mimeType: "application/dash+xml", isFromMainFrame: true))
        XCTAssertEqual(byType.merged(with: byPath),
                       TotusMediaCandidate(url: url, kind: .dash, mimeType: "application/dash+xml", isFromMainFrame: true),
                       "A report without a type keeps the one there is")
    }

    // MARK: - Helpers

    private func kind(_ address: String, _ mimeType: String?) -> TotusMediaKind? {
        guard let url = URL(string: address) else {
            XCTFail("Not a URL: \(address)")
            return nil
        }
        return TotusMediaClassifier.kind(url: url, mimeType: mimeType)
    }
}
