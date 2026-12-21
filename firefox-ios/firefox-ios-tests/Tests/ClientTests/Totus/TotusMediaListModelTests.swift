// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

@MainActor
final class TotusMediaListModelTests: XCTestCase {
    private let option = TotusMediaOption(width: 1280, height: 720, bandwidth: 2_000_000, hasSeparateAudio: false)

    func testStatus_aFileIsReadyAndAStreamIsNotRead() throws {
        let file = try candidate("https://cdn.totus.test/movie.mp4", .file)
        let stream = try candidate("https://cdn.totus.test/movie.m3u8", .hls)
        let model = makeModel([file, stream]) { _ in .live }

        XCTAssertEqual(model.status(of: file), .read(.file))
        XCTAssertEqual(model.status(of: stream), .notRead)
    }

    func testRead_keepsWhatTheStreamTurnedOutToBe_andReadsItOnce() async throws {
        let stream = try candidate("https://cdn.totus.test/movie.m3u8", .hls)
        let reads = TotusMediaCalls()
        let result = TotusMediaInspection.options([option], duration: 60)
        let model = makeModel([stream]) { _ in
            reads.record("read")
            return result
        }

        await model.read(stream)
        await model.read(stream)

        XCTAssertEqual(model.status(of: stream), .read(result))
        XCTAssertEqual(reads.values.count, 1)
    }

    func testRead_aProtectedStream_marksThePageProtected() async throws {
        let stream = try candidate("https://cdn.totus.test/movie.m3u8", .hls)
        let other = try candidate("https://cdn.totus.test/other.mpd", .dash)
        let marked = TotusMediaCalls()
        let model = TotusMediaListModel(
            media: Self.media([stream, other]),
            inspect: { _ in .protected("com.apple.streamingkeydelivery") },
            markProtected: { marker in
                marked.record(marker)
                var media = Self.media([stream, other])
                media.markProtected(marker)
                return media
            }
        )

        await model.read(stream)

        XCTAssertEqual(marked.values, ["com.apple.streamingkeydelivery"])
        XCTAssertTrue(model.media.isProtected)
        XCTAssertEqual(model.media.candidates, [])
        XCTAssertEqual(model.statuses, [:])
    }

    func testUpdate_dropsWhatWasReadOfCandidatesThePageNoLongerHas() async throws {
        let stream = try candidate("https://cdn.totus.test/movie.m3u8", .hls)
        let later = try candidate("https://cdn.totus.test/later.m3u8", .hls)
        let model = makeModel([stream]) { _ in .live }
        await model.read(stream)

        model.update(Self.media([later]))

        XCTAssertEqual(model.media.candidates, [later])
        XCTAssertEqual(model.statuses, [:])
        XCTAssertEqual(model.status(of: stream), .notRead)
    }

    func testRead_aFileOrACandidateThePageDoesNotHave_readsNothing() async throws {
        let file = try candidate("https://cdn.totus.test/movie.mp4", .file)
        let stranger = try candidate("https://cdn.totus.test/elsewhere.m3u8", .hls)
        let reads = TotusMediaCalls()
        let model = makeModel([file]) { _ in
            reads.record("read")
            return .live
        }

        await model.read(file)
        await model.read(stranger)

        XCTAssertEqual(reads.values, [])
        XCTAssertEqual(model.statuses, [:])
    }

    // MARK: - Format

    func testFormat_namesSubtitlesAndOptions() throws {
        let embedded = TotusMediaCandidate(url: try XCTUnwrap(URL(string: "https://cdn.totus.test/v/movie.m3u8?x=1")),
                                           kind: .hls,
                                           mimeType: nil,
                                           isFromMainFrame: false)
        let root = try XCTUnwrap(URL(string: "https://cdn.totus.test/"))
        let separate = TotusMediaOption(width: nil, height: 1080, bandwidth: 4_500_000, hasSeparateAudio: true)
        let unknown = TotusMediaOption(width: nil, height: nil, bandwidth: 0, hasSeparateAudio: false)

        XCTAssertEqual(TotusMediaListFormat.name(of: embedded.url), "movie.m3u8")
        XCTAssertEqual(TotusMediaListFormat.name(of: root), "cdn.totus.test")
        XCTAssertEqual(TotusMediaListFormat.subtitle(of: embedded),
                       "\(TotusStrings.Media.hls) · cdn.totus.test · \(TotusStrings.Media.embedded)")
        XCTAssertEqual(TotusMediaListFormat.describe(option, duration: 3_723), "720p · 2.0 Mbps · 1:02:03")
        XCTAssertEqual(TotusMediaListFormat.describe(separate, duration: nil),
                       "1080p · 4.5 Mbps · \(TotusStrings.Media.separateAudio)")
        XCTAssertEqual(TotusMediaListFormat.describe(unknown, duration: .infinity), "—")
        XCTAssertEqual(TotusMediaListFormat.clock(65.4), "1:05")
        XCTAssertEqual(TotusMediaListFormat.clock(-3), "0:00")
    }

    // MARK: - The tab's sniffer and downloads

    func testSniffer_keepsTheListOnScreenUpToDateAndMarksThePageProtectedForIt() async throws {
        let sniffer = TotusMediaSniffer(nativeToken: "token")
        let stream = try candidate("https://cdn.totus.test/movie.m3u8", .hls)
        let model = TotusMediaListModel(media: sniffer.page,
                                        inspect: { _ in .protected("SAMPLE-AES") },
                                        markProtected: { sniffer.markProtected($0) })
        sniffer.list = model

        sniffer.receive(.media(url: stream.url, mimeType: nil, source: "fetch"), isFromMainFrame: true)
        let listed = model.media.candidates
        await model.read(stream)

        XCTAssertEqual(listed, [stream])
        XCTAssertEqual(sniffer.page.protection, "SAMPLE-AES")
        XCTAssertEqual(model.media, sniffer.page)
    }

    func testDownloadRequest_carriesTheRefererAndTheTypeTheFileNameComesWith() throws {
        let movie = TotusMediaCandidate(url: try XCTUnwrap(URL(string: "https://cdn.totus.test/v/movie.mp4")),
                                        kind: .file,
                                        mimeType: "Video/MP4; codecs=\"avc1\"",
                                        isFromMainFrame: true)
        let untyped = try candidate("https://cdn.totus.test/v/clip.webm", .file)
        let page = URL(string: "https://watch.totus.test/videos/42")

        let (request, response) = TotusMediaDownload.request(for: movie, page: page)
        let (_, untypedResponse) = TotusMediaDownload.request(for: untyped, page: nil)

        XCTAssertEqual(request.url, movie.url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://watch.totus.test/")
        XCTAssertEqual(response.mimeType, "video/mp4")
        XCTAssertEqual(response.suggestedFilename, "movie.mp4")
        XCTAssertEqual(untypedResponse.mimeType, "application/octet-stream")
        XCTAssertTrue(TotusMediaDownload.protectedPage("drm").isProtected)
    }

    // MARK: - Helpers

    private func makeModel(_ candidates: [TotusMediaCandidate],
                           inspect: @escaping @MainActor (TotusMediaCandidate) async -> TotusMediaInspection)
        -> TotusMediaListModel {
        TotusMediaListModel(media: Self.media(candidates), inspect: inspect) { marker in
            var media = Self.media(candidates)
            media.markProtected(marker)
            return media
        }
    }

    private static func media(_ candidates: [TotusMediaCandidate]) -> TotusPageMedia {
        var media = TotusPageMedia()
        for candidate in candidates {
            media.add(candidate)
        }
        return media
    }

    private func candidate(_ address: String, _ kind: TotusMediaKind) throws -> TotusMediaCandidate {
        TotusMediaCandidate(url: try XCTUnwrap(URL(string: address)), kind: kind, mimeType: nil, isFromMainFrame: true)
    }
}

@MainActor
private final class TotusMediaCalls {
    private(set) var values: [String] = []

    func record(_ value: String) {
        values.append(value)
    }
}
