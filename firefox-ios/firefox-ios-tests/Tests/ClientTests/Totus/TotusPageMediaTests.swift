// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusPageMediaTests: XCTestCase {
    func testAdd_keepsTheOrderAndOneCandidatePerURL() {
        var media = TotusPageMedia()

        XCTAssertTrue(media.add(candidate("master.m3u8", .hls)))
        XCTAssertTrue(media.add(candidate("movie.mp4", .file)))
        XCTAssertFalse(media.add(candidate("master.m3u8", .hls)), "The same candidate again changes nothing")

        XCTAssertEqual(media.candidates.map(\.url.lastPathComponent), ["master.m3u8", "movie.mp4"])
        XCTAssertEqual(TotusPageMedia().limit, TotusPageMedia.defaultLimit)
    }

    func testAdd_takesWhatALaterReportAddsAtTheSameURL() {
        var media = TotusPageMedia()
        media.add(candidate("stream", .file, mimeType: nil, isFromMainFrame: false))

        XCTAssertTrue(media.add(candidate("stream", .hls, mimeType: "application/x-mpegurl", isFromMainFrame: false)))
        XCTAssertTrue(media.add(candidate("stream", .file, mimeType: nil, isFromMainFrame: true)))
        XCTAssertFalse(media.add(candidate("stream", .file, mimeType: nil, isFromMainFrame: false)))

        XCTAssertEqual(media.candidates,
                       [candidate("stream", .hls, mimeType: "application/x-mpegurl", isFromMainFrame: true)])
    }

    func testAdd_stopsAtTheLimitButStillImprovesWhatItHas() {
        var media = TotusPageMedia(limit: 2)
        media.add(candidate("a.mp4", .file))
        media.add(candidate("b.mp4", .file))

        XCTAssertFalse(media.add(candidate("c.mp4", .file)))
        XCTAssertTrue(media.add(candidate("b.mp4", .file, mimeType: "video/mp4")))

        XCTAssertEqual(media.candidates.map(\.url.lastPathComponent), ["a.mp4", "b.mp4"])
        XCTAssertEqual(TotusPageMedia(limit: -1).limit, 0)
    }

    func testNoteMediaSource_changesOnce() {
        var media = TotusPageMedia()

        XCTAssertTrue(media.noteMediaSource())
        XCTAssertFalse(media.noteMediaSource())

        XCTAssertTrue(media.usesMediaSource)
    }

    func testMarkProtected_dropsEveryCandidateAndTakesNothingMore() {
        var media = TotusPageMedia()
        media.add(candidate("master.m3u8", .hls))

        XCTAssertTrue(media.markProtected("com.apple.fps.1_0"))

        XCTAssertTrue(media.isProtected)
        XCTAssertEqual(media.protection, "com.apple.fps.1_0")
        XCTAssertTrue(media.candidates.isEmpty)
        XCTAssertFalse(media.add(candidate("movie.mp4", .file)))
        XCTAssertFalse(media.noteMediaSource())
        XCTAssertFalse(media.markProtected("encrypted"))
        XCTAssertTrue(media.candidates.isEmpty)
        XCTAssertEqual(media.protection, "com.apple.fps.1_0", "The first reason stays")
    }

    func testMarkProtected_withoutAReason_isStillProtected() {
        var media = TotusPageMedia()

        media.markProtected("")

        XCTAssertTrue(media.isProtected)
        XCTAssertFalse(media.protection?.isEmpty ?? true)
    }

    // MARK: - Helpers

    private func candidate(_ name: String,
                           _ kind: TotusMediaKind,
                           mimeType: String? = nil,
                           isFromMainFrame: Bool = true) -> TotusMediaCandidate {
        let url = URL(string: "https://media.totus.test/\(name)") ?? URL(fileURLWithPath: "/")
        return TotusMediaCandidate(url: url, kind: kind, mimeType: mimeType, isFromMainFrame: isFromMainFrame)
    }
}
