// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

@MainActor
final class TotusMediaInspectorTests: XCTestCase {
    private static let page = URL(string: "https://watch.totus.test/videos/42?t=1#top")

    // MARK: - HLS

    func testInspect_aMediaPlaylist_isOneOptionWithItsLength() async throws {
        let server = TotusFakeMediaServer(["https://cdn.totus.test/movie.m3u8": Self.mediaPlaylist])

        let result = await inspect(try candidate("https://cdn.totus.test/movie.m3u8", .hls), server)

        XCTAssertEqual(result, .options([TotusMediaOption(width: nil, height: nil, bandwidth: 0, hasSeparateAudio: false)],
                                        duration: 15.5))
        XCTAssertEqual(server.requested, ["https://cdn.totus.test/movie.m3u8"])
    }

    func testInspect_aMultivariantPlaylist_listsItsVariantsBestFirstAfterReadingTheBestOne() async throws {
        let server = TotusFakeMediaServer([
            "https://cdn.totus.test/main.m3u8": Self.multivariantPlaylist,
            "https://cdn.totus.test/high.m3u8": Self.mediaPlaylist,
        ])

        let result = await inspect(try candidate("https://cdn.totus.test/main.m3u8", .hls), server)

        XCTAssertEqual(result, .options([
            TotusMediaOption(width: 1920, height: 1080, bandwidth: 5_000_000, hasSeparateAudio: true),
            TotusMediaOption(width: 640, height: 360, bandwidth: 800_000, hasSeparateAudio: false),
        ], duration: 15.5))
        let expectedRequests = ["https://cdn.totus.test/main.m3u8", "https://cdn.totus.test/high.m3u8"]
        XCTAssertEqual(server.requested, expectedRequests, "Only the best variant is read")
    }

    func testInspect_aVariantWithFairPlay_isProtected() async throws {
        let server = TotusFakeMediaServer([
            "https://cdn.totus.test/main.m3u8": Self.multivariantPlaylist,
            "https://cdn.totus.test/high.m3u8": """
            #EXTM3U
            #EXT-X-TARGETDURATION:10
            #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://key-1",KEYFORMAT="com.apple.streamingkeydelivery",KEYFORMATVERSIONS="1"
            #EXTINF:10,
            segment-0.ts
            #EXT-X-ENDLIST
            """,
        ])

        let result = await inspect(try candidate("https://cdn.totus.test/main.m3u8", .hls), server)

        guard case .protected = result else {
            return XCTFail("A FairPlay playlist is protected, not \(result)")
        }
    }

    func testInspect_aPlaylistWithoutAnEnd_isLive() async throws {
        let server = TotusFakeMediaServer(["https://cdn.totus.test/live.m3u8": """
            #EXTM3U
            #EXT-X-TARGETDURATION:4
            #EXT-X-MEDIA-SEQUENCE:120
            #EXTINF:4,
            segment-120.ts
            """])

        let result = await inspect(try candidate("https://cdn.totus.test/live.m3u8", .hls), server)

        XCTAssertEqual(result, .live)
    }

    func testInspect_anErrorStatusTextThatIsNoPlaylistAndAFailedRequest_areNotOptions() async throws {
        let server = TotusFakeMediaServer([
            "https://cdn.totus.test/page.m3u8": "<html></html>",
        ], statuses: ["https://cdn.totus.test/denied.m3u8": 403])

        let denied = await inspect(try candidate("https://cdn.totus.test/denied.m3u8", .hls), server)
        let html = await inspect(try candidate("https://cdn.totus.test/page.m3u8", .hls), server)
        let missing = await inspect(try candidate("https://cdn.totus.test/missing.m3u8", .hls), server)

        XCTAssertEqual(denied, .failed("HTTP 403"))
        XCTAssertEqual(html, .unsupported("not a playlist"))
        guard case .failed = missing else {
            return XCTFail("A request that throws fails, not \(missing)")
        }
    }

    func testInspect_aPlaylistLargerThanTheLimit_isNotParsed() async throws {
        let large = "#EXTM3U\n" + String(repeating: "#", count: TotusMediaInspector.maximumSize)
        let server = TotusFakeMediaServer(["https://cdn.totus.test/large.m3u8": large])

        let result = await inspect(try candidate("https://cdn.totus.test/large.m3u8", .hls), server)

        XCTAssertEqual(result, .failed("larger than \(TotusMediaInspector.maximumSize) bytes"))
    }

    // MARK: - DASH and files

    func testInspect_aDASHManifest_listsItsVideoBestFirstAndNotesTheSeparateAudio() async throws {
        let server = TotusFakeMediaServer(["https://cdn.totus.test/movie.mpd": Self.manifest])

        let result = await inspect(try candidate("https://cdn.totus.test/movie.mpd", .dash), server)

        XCTAssertEqual(result, .options([
            TotusMediaOption(width: 1280, height: 720, bandwidth: 2_000_000, hasSeparateAudio: true),
            TotusMediaOption(width: 640, height: 360, bandwidth: 600_000, hasSeparateAudio: true),
        ], duration: 6))
    }

    func testInspect_aDASHManifestWithContentProtection_isProtected() async throws {
        let protected = Self.manifest.replacingOccurrences(
            of: "<Representation id=\"v360\"",
            with: "<ContentProtection schemeIdUri=\"urn:mpeg:dash:mp4protection:2011\" value=\"cenc\"/>"
                + "<Representation id=\"v360\""
        )
        let server = TotusFakeMediaServer(["https://cdn.totus.test/movie.mpd": protected])

        let result = await inspect(try candidate("https://cdn.totus.test/movie.mpd", .dash), server)

        XCTAssertEqual(result, .protected("urn:mpeg:dash:mp4protection:2011"))
    }

    func testInspect_aFile_isNeverRequested() async throws {
        let server = TotusFakeMediaServer([:])

        let result = await inspect(try candidate("https://cdn.totus.test/movie.mp4", .file), server)

        XCTAssertEqual(result, .file)
        XCTAssertEqual(server.requested, [])
    }

    // MARK: - Referer

    func testInspect_sendsTheRefererWebKitWouldSend() async throws {
        let server = TotusFakeMediaServer([
            "https://cdn.totus.test/movie.m3u8": Self.mediaPlaylist,
            "https://watch.totus.test/own.m3u8": Self.mediaPlaylist,
        ])

        _ = await inspect(try candidate("https://cdn.totus.test/movie.m3u8", .hls), server)
        _ = await inspect(try candidate("https://watch.totus.test/own.m3u8", .hls), server)

        XCTAssertEqual(server.referers, ["https://watch.totus.test/", "https://watch.totus.test/videos/42?t=1"])
    }

    func testReferer_followsStrictOriginWhenCrossOrigin() throws {
        let page = try XCTUnwrap(URL(string: "https://user:pass@watch.totus.test:8443/a/b?q=1#frag"))
        let samePlace = try XCTUnwrap(URL(string: "https://watch.totus.test:8443/c.m3u8"))
        let otherPort = try XCTUnwrap(URL(string: "https://watch.totus.test/c.m3u8"))
        let insecure = try XCTUnwrap(URL(string: "http://cdn.totus.test/c.m3u8"))
        let insecurePage = try XCTUnwrap(URL(string: "http://watch.totus.test/a"))

        XCTAssertEqual(TotusMediaInspector.referer(page: page, target: samePlace), "https://watch.totus.test:8443/a/b?q=1")
        XCTAssertEqual(TotusMediaInspector.referer(page: page, target: otherPort), "https://watch.totus.test:8443/")
        XCTAssertNil(TotusMediaInspector.referer(page: page, target: insecure), "No Referer from https to http")
        XCTAssertEqual(TotusMediaInspector.referer(page: insecurePage, target: insecure), "http://watch.totus.test/")
        XCTAssertNil(TotusMediaInspector.referer(page: nil, target: samePlace))
        XCTAssertNil(TotusMediaInspector.referer(page: URL(string: "about:blank"), target: samePlace))
    }

    // MARK: - Helpers

    private func inspect(_ candidate: TotusMediaCandidate,
                         _ server: TotusFakeMediaServer) async -> TotusMediaInspection {
        let inspector = TotusMediaInspector(page: Self.page) { request in
            try server.respond(to: request)
        }
        return await inspector.inspect(candidate)
    }

    private func candidate(_ address: String, _ kind: TotusMediaKind) throws -> TotusMediaCandidate {
        TotusMediaCandidate(url: try XCTUnwrap(URL(string: address)), kind: kind, mimeType: nil, isFromMainFrame: true)
    }

    private static let mediaPlaylist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXTINF:10.0,
        segment-0.ts
        #EXTINF:5.5,
        segment-1.ts
        #EXT-X-ENDLIST
        """

    private static let multivariantPlaylist = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="English",LANGUAGE="en",DEFAULT=YES,URI="audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,AUDIO="audio"
        high.m3u8
        """

    private static let manifest = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT6S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <SegmentTemplate media="$RepresentationID$/$Number$.m4s" initialization="$RepresentationID$/init.mp4"
                               duration="2"/>
              <Representation id="v360" bandwidth="600000" width="640" height="360"/>
              <Representation id="v720" bandwidth="2000000" width="1280" height="720"/>
            </AdaptationSet>
            <AdaptationSet contentType="audio" mimeType="audio/mp4">
              <SegmentTemplate media="$RepresentationID$/$Number$.m4s" initialization="$RepresentationID$/init.mp4"
                               duration="2"/>
              <Representation id="a128" bandwidth="128000"/>
            </AdaptationSet>
          </Period>
        </MPD>
        """
}

/// Answers requests from fixed bodies; a URL with neither a body nor a status throws.
@MainActor
final class TotusFakeMediaServer {
    private let bodies: [String: String]
    private let statuses: [String: Int]
    private(set) var requested: [String] = []
    private(set) var referers: [String] = []

    init(_ bodies: [String: String], statuses: [String: Int] = [:]) {
        self.bodies = bodies
        self.statuses = statuses
    }

    func respond(to request: URLRequest) throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        requested.append(url.absoluteString)
        if let referer = request.value(forHTTPHeaderField: "Referer") {
            referers.append(referer)
        }
        let status = statuses[url.absoluteString] ?? 200
        guard let body = bodies[url.absoluteString] ?? (status == 200 ? nil : "") else {
            throw URLError(.cannotConnectToHost)
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url,
                                                     statusCode: status,
                                                     httpVersion: "HTTP/1.1",
                                                     headerFields: nil))
        return (Data(body.utf8), response)
    }
}
