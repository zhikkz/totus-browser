// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusHLSPlaylistParserTests: XCTestCase {
    private let baseURL = URL(string: "https://cdn.example.com/videos/master.m3u8")!

    // MARK: - Multivariant playlists

    func testParse_aMultivariantPlaylist_listsEveryVariant() throws {
        let text = """
        #EXTM3U
        #EXT-X-VERSION:6
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-STREAM-INF:BANDWIDTH=1280000,AVERAGE-BANDWIDTH=1000000,RESOLUTION=640x360,\
        CODECS="avc1.4d401e,mp4a.40.2",FRAME-RATE=29.970,AUDIO="aac"
        low/index.m3u8
        # A comment, not a tag
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",SUBTITLES="subs"
        https://other.example.org/hd/index.m3u8
        #EXT-X-STREAM-INF: BANDWIDTH=64000 , CODECS="mp4a.40.2"
        /audio-only.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=200000
        ../shared/tiny.m3u8
        """
        let variants = try parseMultivariant(text).variants

        XCTAssertEqual(variants.count, 4)
        XCTAssertEqual(variants.first, TotusHLSVariant(
            url: try url("https://cdn.example.com/videos/low/index.m3u8"),
            bandwidth: 1_280_000,
            averageBandwidth: 1_000_000,
            width: 640,
            height: 360,
            codecs: "avc1.4d401e,mp4a.40.2",
            frameRate: 29.97,
            audioGroupID: "aac",
            subtitlesGroupID: nil
        ))
        XCTAssertEqual(variants.map(\.url.absoluteString), [
            "https://cdn.example.com/videos/low/index.m3u8",
            "https://other.example.org/hd/index.m3u8",
            "https://cdn.example.com/audio-only.m3u8",
            "https://cdn.example.com/shared/tiny.m3u8",
        ])
        XCTAssertEqual(variants.map(\.bandwidth), [1_280_000, 6_000_000, 64000, 200_000])
        XCTAssertEqual(variants.map(\.codecs), ["avc1.4d401e,mp4a.40.2", "avc1.640028,mp4a.40.2", "mp4a.40.2", nil])
        XCTAssertEqual(variants.map(\.width), [640, 1920, nil, nil])
        XCTAssertEqual(variants.map(\.height), [360, 1080, nil, nil])
        XCTAssertEqual(variants.map(\.subtitlesGroupID), [nil, "subs", nil, nil])
        XCTAssertEqual(variants.map(\.averageBandwidth), [1_000_000, nil, nil, nil])
    }

    func testParse_aMultivariantPlaylist_listsEveryRendition() throws {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="English",LANGUAGE="en",DEFAULT=YES,URI="audio/en.m3u8"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="Deutsch",LANGUAGE="de",DEFAULT=NO,URI="audio/de.m3u8"
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English, SDH",URI="https://subs.example.org/en.m3u8"
        #EXT-X-MEDIA:TYPE=CLOSED-CAPTIONS,GROUP-ID="cc",NAME="CC1",INSTREAM-ID="CC1"
        #EXT-X-MEDIA:TYPE=VIDEO,GROUP-ID="angles",NAME="Wide",URI="wide/index.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=1280000,AUDIO="aac",SUBTITLES="subs",CLOSED-CAPTIONS="cc"
        low/index.m3u8
        """
        let renditions = try parseMultivariant(text).renditions

        XCTAssertEqual(renditions, [
            TotusHLSRendition(
                kind: .audio,
                groupID: "aac",
                name: "English",
                language: "en",
                isDefault: true,
                url: try url("https://cdn.example.com/videos/audio/en.m3u8")
            ),
            TotusHLSRendition(
                kind: .audio,
                groupID: "aac",
                name: "Deutsch",
                language: "de",
                isDefault: false,
                url: try url("https://cdn.example.com/videos/audio/de.m3u8")
            ),
            TotusHLSRendition(
                kind: .subtitles,
                groupID: "subs",
                name: "English, SDH",
                language: nil,
                isDefault: false,
                url: try url("https://subs.example.org/en.m3u8")
            ),
            TotusHLSRendition(kind: .closedCaptions, groupID: "cc", name: "CC1", language: nil, isDefault: false, url: nil),
            TotusHLSRendition(
                kind: .video,
                groupID: "angles",
                name: "Wide",
                language: nil,
                isDefault: false,
                url: try url("https://cdn.example.com/videos/wide/index.m3u8")
            ),
        ])
    }

    func testParse_aMultivariantPlaylist_ignoresIFrameStreams() throws {
        let text = """
        #EXTM3U
        #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=86000,URI="iframes.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=1280000
        low/index.m3u8
        """
        let variants = try parseMultivariant(text).variants

        XCTAssertEqual(variants.map(\.url.absoluteString), ["https://cdn.example.com/videos/low/index.m3u8"])
    }

    func testParse_aStreamWithoutBandwidth_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=640x360\nlow/index.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=fast\nlow/index.m3u8\n")
    }

    func testParse_aStreamWithoutURI_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n")
    }

    func testParse_streamsAndSegmentsInOnePlaylist_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nlow.m3u8\n#EXTINF:4,\nsegment.ts\n")
    }

    func testParse_aProtectedSessionKey_isProtectedContent() {
        assertProtected("""
        #EXTM3U
        #EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="skd://asset",KEYFORMAT="com.apple.streamingkeydelivery"
        #EXT-X-STREAM-INF:BANDWIDTH=1280000
        low/index.m3u8
        """)
    }

    func testParse_anIdentitySessionKey_isIgnored() throws {
        let text = """
        #EXTM3U
        #EXT-X-SESSION-KEY:METHOD=AES-128,URI="key.bin"
        #EXT-X-STREAM-INF:BANDWIDTH=1280000
        low/index.m3u8
        """
        XCTAssertEqual(try parseMultivariant(text).variants.count, 1)
    }

    // MARK: - Media playlists

    func testParse_aMediaPlaylist_listsEverySegmentInOrder() throws {
        let text = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXT-X-MEDIA-SEQUENCE:42
        #EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00.000Z
        #EXTINF:9.009,First segment
        seg42.ts
        #EXTINF:10
        https://media.example.org/seg43.ts
        #EXTINF: 3.5 ,
        ../shared/seg44.ts
        #EXT-X-ENDLIST
        """
        let playlist = try parseMedia(text)

        XCTAssertTrue(playlist.isComplete)
        XCTAssertEqual(playlist.segments.map(\.sequence), [42, 43, 44])
        XCTAssertEqual(playlist.segments.map(\.duration), [9.009, 10, 3.5])
        XCTAssertEqual(playlist.duration, 22.509, accuracy: 0.000_001)
        XCTAssertEqual(playlist.segments.map(\.resource.url.absoluteString), [
            "https://cdn.example.com/videos/seg42.ts",
            "https://media.example.org/seg43.ts",
            "https://cdn.example.com/shared/seg44.ts",
        ])
        XCTAssertEqual(playlist.segments.map(\.resource.byteRange), [nil, nil, nil])
        XCTAssertEqual(playlist.segments.map(\.initialization), [nil, nil, nil])
        XCTAssertEqual(playlist.segments.map(\.key), [nil, nil, nil])
        XCTAssertEqual(playlist.segments.map(\.isDiscontinuity), [false, false, false])
    }

    func testParse_aPlaylistWithoutEndList_isLive() throws {
        let playlist = try parseMedia("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nlive1.ts\n#EXTINF:6,\nlive2.ts\n")

        XCTAssertFalse(playlist.isComplete)
        XCTAssertEqual(playlist.segments.map(\.sequence), [0, 1])
    }

    func testParse_playlistTypes_onlyVODIsComplete() throws {
        XCTAssertTrue(try parseMedia("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:6,\na.ts\n").isComplete)
        XCTAssertFalse(try parseMedia("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXTINF:6,\na.ts\n").isComplete)
    }

    func testParse_onlyTheHeader_isAnEmptyMediaPlaylist() throws {
        let playlist = try parseMedia("#EXTM3U\n#EXT-X-VERSION:3\n")

        XCTAssertEqual(playlist, TotusMediaPlaylist(segments: [], isComplete: false))
    }

    func testParse_aURIWithoutEXTINF_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-TARGETDURATION:6\nsegment.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:6,\na.ts\nb.ts\n")
    }

    func testParse_anEXTINFWithoutURI_isMalformed() {
        assertMalformed("#EXTM3U\n#EXTINF:6,\n#EXTINF:6,\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:6,\na.ts\n#EXTINF:6,\n")
    }

    func testParse_aNonNumericDuration_isMalformed() {
        assertMalformed("#EXTM3U\n#EXTINF:six,\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:-1,\na.ts\n")
    }

    func testParse_aURIWithASpace_isPercentEncoded() throws {
        let playlist = try parseMedia("#EXTM3U\n#EXTINF:6,\nsegment 1.ts\n")
        let urls = playlist.segments.map(\.resource.url.absoluteString)

        XCTAssertEqual(urls, ["https://cdn.example.com/videos/segment%201.ts"])
    }

    func testParse_discontinuity_marksOnlyTheNextSegment() throws {
        let text = """
        #EXTM3U
        #EXTINF:4,
        a.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:4,
        ad1.ts
        #EXTINF:4,
        ad2.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:4,
        b.ts
        """
        let playlist = try parseMedia(text)

        XCTAssertEqual(playlist.segments.map(\.isDiscontinuity), [false, true, false, true])
    }

    // MARK: - Keys

    func testParse_anAES128Key_appliesUntilTheNextKey() throws {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA-SEQUENCE:258
        #EXTINF:4,
        clear.ts
        #EXT-X-KEY:METHOD=AES-128,URI="keys/key1.bin"
        #EXTINF:4,
        a.ts
        #EXTINF:4,
        b.ts
        #EXT-X-KEY:METHOD=AES-128,URI="/keys/key2.bin",IV=0x000102030405060708090A0B0C0D0E0F,KEYFORMAT="identity"
        #EXTINF:4,
        c.ts
        #EXT-X-KEY:METHOD=NONE
        #EXTINF:4,
        d.ts
        #EXT-X-ENDLIST
        """
        let segments = try parseMedia(text).segments
        let firstKey = try TotusSegmentKey(url: url("https://cdn.example.com/videos/keys/key1.bin"), iv: nil)
        let explicitIV = Data((0..<16).map { UInt8($0) })
        let secondKey = try TotusSegmentKey(url: url("https://cdn.example.com/keys/key2.bin"), iv: explicitIV)

        XCTAssertEqual(segments.map(\.sequence), [258, 259, 260, 261, 262])
        XCTAssertEqual(segments.map(\.key), [nil, firstKey, firstKey, secondKey, nil])
        XCTAssertEqual(firstKey.initializationVector(forSequence: 259), Data(count: 14) + Data([0x01, 0x03]))
        XCTAssertEqual(firstKey.initializationVector(forSequence: 260), Data(count: 14) + Data([0x01, 0x04]))
        XCTAssertEqual(secondKey.initializationVector(forSequence: 261), explicitIV)
    }

    func testInitializationVector_withoutAnIV_isTheBigEndianSequence() throws {
        let key = try TotusSegmentKey(url: url("https://cdn.example.com/key.bin"), iv: nil)
        let iv = key.initializationVector(forSequence: 0x0102_0304_0506_0708)

        XCTAssertEqual(iv.count, 16)
        XCTAssertEqual(iv.prefix(8), Data(count: 8))
        XCTAssertEqual(Data(iv.suffix(8)), Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]))
    }

    func testParse_anUppercaseIVPrefix_parses() throws {
        let text = """
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0X0F0E0D0C0B0A09080706050403020100
        #EXTINF:4,
        a.ts
        """
        let segments = try parseMedia(text).segments
        let key = try XCTUnwrap(segments.first?.key)

        XCTAssertEqual(key.iv, Data([15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]))
    }

    func testParse_aBadIV_isMalformed() {
        let badIVs = [
            "0x0102",
            "000102030405060708090a0b0c0d0e0f",
            "0x000102030405060708090a0b0c0d0e0g",
            "0x000102030405060708090a0b0c0d0e0f00",
            "\"0x000102030405060708090a0b0c0d0e\"",
        ]
        for iv in badIVs {
            assertMalformed("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",IV=\(iv)\n#EXTINF:4,\na.ts\n")
        }
    }

    func testParse_anAES128KeyWithoutURI_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128\n#EXTINF:4,\na.ts\n")
    }

    func testParse_aFairPlayKey_isProtectedContent() {
        assertProtected("""
        #EXTM3U
        #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://asset",KEYFORMAT="com.apple.streamingkeydelivery",KEYFORMATVERSIONS="1"
        #EXTINF:4,
        a.ts
        """)
        assertProtected("""
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="skd://asset",KEYFORMAT="com.apple.streamingkeydelivery"
        #EXTINF:4,
        a.ts
        """)
    }

    func testParse_sampleAES_isProtectedContent() {
        assertProtected("#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"key.bin\"\n#EXTINF:4,\na.ts\n")
        assertProtected("#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES-CTR,URI=\"key.bin\"\n#EXTINF:4,\na.ts\n")
        assertProtected("#EXTM3U\n#EXT-X-KEY:METHOD=ISO-23001-7,URI=\"key.bin\"\n#EXTINF:4,\na.ts\n")
        assertProtected("#EXTM3U\n#EXT-X-KEY:METHOD=AES-256,URI=\"key.bin\"\n#EXTINF:4,\na.ts\n")
    }

    func testParse_aWidevineKeyFormat_isProtectedContent() {
        assertProtected("""
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="data:text/plain;base64,AAAA",\
        KEYFORMAT="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed",KEYFORMATVERSIONS="1"
        #EXTINF:4,
        a.ts
        """)
    }

    func testParse_aNoneKeyWithAKeyFormatOtherThanIdentity_isProtectedContent() {
        assertProtected("""
        #EXTM3U
        #EXT-X-KEY:METHOD=NONE,KEYFORMAT="com.apple.streamingkeydelivery"
        #EXTINF:4,
        a.ts
        """)
    }

    func testParse_aProtectedKeyAfterClearSegments_isProtectedContent() {
        assertProtected("""
        #EXTM3U
        #EXTINF:4,
        clear.ts
        #EXT-X-KEY:METHOD=SAMPLE-AES,URI="key.bin"
        #EXTINF:4,
        protected.ts
        """)
    }

    // MARK: - Byte ranges and initialization sections

    func testParse_aMapWithAByteRange_isTheInitializationOfFollowingSegments() throws {
        let text = """
        #EXTM3U
        #EXT-X-MAP:URI="init.mp4",BYTERANGE="720@100"
        #EXTINF:4,
        a.m4s
        #EXTINF:4,
        b.m4s
        #EXT-X-MAP:URI="init2.mp4",BYTERANGE="512"
        #EXTINF:4,
        c.m4s
        #EXT-X-MAP:URI="init3.mp4"
        #EXTINF:4,
        d.m4s
        """
        let segments = try parseMedia(text).segments
        let first = try TotusMediaResource(
            url: url("https://cdn.example.com/videos/init.mp4"),
            byteRange: TotusByteRange(offset: 100, length: 720)
        )
        let second = try TotusMediaResource(
            url: url("https://cdn.example.com/videos/init2.mp4"),
            byteRange: TotusByteRange(offset: 0, length: 512)
        )
        let third = try TotusMediaResource(url: url("https://cdn.example.com/videos/init3.mp4"))

        XCTAssertEqual(segments.map(\.initialization), [first, first, second, third])
    }

    func testParse_aMapWithoutURI_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-MAP:BYTERANGE=\"720@0\"\n#EXTINF:4,\na.m4s\n")
    }

    func testParse_aMapAfterAnAES128Key_isEncryptedWithThatKeyUntilTheNextMap() throws {
        let text = """
        #EXTM3U
        #EXT-X-MAP:URI="clear-init.mp4"
        #EXTINF:4,
        a.m4s
        #EXT-X-KEY:METHOD=AES-128,URI="k1.bin",IV=0x000102030405060708090a0b0c0d0e0f
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:4,
        b.m4s
        #EXT-X-KEY:METHOD=AES-128,URI="k2.bin",IV=0x0f0e0d0c0b0a09080706050403020100
        #EXTINF:4,
        c.m4s
        """
        let segments = try parseMedia(text).segments
        let mapKey = try TotusSegmentKey(
            url: url("https://cdn.example.com/videos/k1.bin"),
            iv: Data([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])
        )

        XCTAssertEqual(segments.map(\.initializationKey), [nil, mapKey, mapKey], "A later key does not apply to the map")
        XCTAssertEqual(segments.map { $0.key?.url.lastPathComponent }, [nil, "k1.bin", "k2.bin"])
    }

    func testParse_anEncryptedMapWithoutAnIV_isMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k.bin\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4,\na.m4s\n")
    }

    func testParse_urisThatAreNotHTTP_areUnsupported() {
        assertUnsupported("#EXTM3U\n#EXTINF:4,\nfile:///private/var/mobile/profiles.json\n")
        assertUnsupported("#EXTM3U\n#EXTINF:4,\ndata:video/mp2t;base64,AAAA\n")
        assertUnsupported("#EXTM3U\n#EXT-X-MAP:URI=\"file:///etc/hosts\"\n#EXTINF:4,\na.m4s\n")
        assertUnsupported("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"file:///key\"\n#EXTINF:4,\na.ts\n")
        assertUnsupported("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nftp://cdn.example.com/low.m3u8\n")
    }

    func testParse_anAES128KeyWithAFairPlayURI_isProtectedContent() {
        assertProtected("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"skd://asset\"\n#EXTINF:4,\na.ts\n")
    }

    func testParse_anIFramePlaylist_isUnsupported() {
        assertUnsupported("#EXTM3U\n#EXT-X-I-FRAMES-ONLY\n#EXTINF:4,\n#EXT-X-BYTERANGE:1000@0\na.ts\n")
    }

    func testParse_byteRanges_chainImplicitOffsets() throws {
        let text = """
        #EXTM3U
        #EXTINF:4,
        #EXT-X-BYTERANGE:1000@200
        all.ts
        #EXTINF:4,
        #EXT-X-BYTERANGE:500
        all.ts
        #EXT-X-BYTERANGE:300
        #EXTINF:4,
        all.ts
        #EXTINF:4,
        #EXT-X-BYTERANGE:50@0
        all.ts
        #EXTINF:4,
        whole.ts
        #EXT-X-ENDLIST
        """
        let segments = try parseMedia(text).segments

        XCTAssertEqual(segments.map(\.resource.byteRange), [
            TotusByteRange(offset: 200, length: 1000),
            TotusByteRange(offset: 1200, length: 500),
            TotusByteRange(offset: 1700, length: 300),
            TotusByteRange(offset: 0, length: 50),
            nil,
        ])
        XCTAssertEqual(segments.map(\.resource.url.absoluteString), [
            "https://cdn.example.com/videos/all.ts",
            "https://cdn.example.com/videos/all.ts",
            "https://cdn.example.com/videos/all.ts",
            "https://cdn.example.com/videos/all.ts",
            "https://cdn.example.com/videos/whole.ts",
        ])
    }

    func testParse_anImplicitByteRangeOffsetWithoutAPreviousRangeOfTheSameURI_isMalformed() {
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:500\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:1000@0\na.ts\n#EXTINF:4,\n#EXT-X-BYTERANGE:500\nb.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\na.ts\n#EXTINF:4,\n#EXT-X-BYTERANGE:500\na.ts\n")
    }

    func testParse_anInvalidByteRange_isMalformed() {
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:0@0\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:ten\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:10@-5\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:10@5@6\na.ts\n")
        assertMalformed("#EXTM3U\n#EXTINF:4,\n#EXT-X-BYTERANGE:10@9223372036854775800\na.ts\n")
    }

    func testByteRange_httpRangeHeaderValue_endsAtTheLastByte() {
        XCTAssertEqual(TotusByteRange(offset: 200, length: 1000).httpRangeHeaderValue, "bytes=200-1199")
        XCTAssertEqual(TotusByteRange(offset: 0, length: 1).httpRangeHeaderValue, "bytes=0-0")
    }

    // MARK: - Text and attribute lists

    func testParse_crlfAndCRLineEndingsAndAByteOrderMark_parse() throws {
        let text = "\u{FEFF}#EXTM3U\r\n#EXT-X-TARGETDURATION:6\r\n\r\n#EXTINF:6.0,\r\n  seg0.ts  \r\n"
            + "#EXTINF:5.5,\rseg1.ts\r#EXT-X-ENDLIST\r\n"
        let playlist = try parseMedia(text)

        XCTAssertTrue(playlist.isComplete)
        XCTAssertEqual(playlist.segments.map(\.duration), [6, 5.5])
        XCTAssertEqual(playlist.segments.map(\.resource.url.absoluteString), [
            "https://cdn.example.com/videos/seg0.ts",
            "https://cdn.example.com/videos/seg1.ts",
        ])
    }

    func testParse_utf8DataWithAByteOrderMark_parses() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("#EXTM3U\r\n#EXTINF:6,\r\nseg0.ts\r\n#EXT-X-ENDLIST\r\n".utf8)
        let playlist = try TotusHLSPlaylistParser.parse(data, baseURL: baseURL)
        let urls = playlist.mediaPlaylist?.segments.map(\.resource.url.absoluteString)

        XCTAssertEqual(urls, ["https://cdn.example.com/videos/seg0.ts"])
    }

    func testParse_invalidUTF8Data_isNotAPlaylist() {
        let data = Data("#EXTM3U\n#EXTINF:6,\n".utf8) + Data([0xC3, 0x28, 0xA0, 0xA1]) + Data(".ts\n".utf8)

        XCTAssertThrowsError(try TotusHLSPlaylistParser.parse(data, baseURL: baseURL)) { error in
            XCTAssertEqual(error as? TotusMediaError, .notAPlaylist)
        }
    }

    func testParse_anHTMLPage_isNotAPlaylist() {
        let texts = [
            "<!DOCTYPE html>\n<html><body>#EXTM3U</body></html>\n",
            "",
            "\n\n",
            "#EXTINF:6,\nsegment.ts\n",
        ]
        for text in texts {
            XCTAssertThrowsError(try parse(text)) { error in
                XCTAssertEqual(error as? TotusMediaError, .notAPlaylist)
            }
        }
    }

    func testParse_badAttributeLists_areMalformed() {
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,CODECS=\"avc1\nlow.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,CODECS=\"avc1\"x\nlow.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,BANDWIDTH=2000\nlow.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION\nlow.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-STREAM-INF:BAND WIDTH=1000\nlow.m3u8\n")
        assertMalformed("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,METHOD=SAMPLE-AES,URI=\"key.bin\"\n#EXTINF:4,\na.ts\n")
    }

    // MARK: - Helpers

    private func url(_ string: String) throws -> URL {
        try XCTUnwrap(URL(string: string))
    }

    private func parse(_ text: String) throws -> TotusHLSPlaylist {
        try TotusHLSPlaylistParser.parse(text, baseURL: baseURL)
    }

    private func parseMedia(_ text: String) throws -> TotusMediaPlaylist {
        let playlist = try parse(text)
        return try XCTUnwrap(playlist.mediaPlaylist, "Not a media playlist: \(playlist)")
    }

    private func parseMultivariant(_ text: String) throws -> TotusHLSMasterPlaylist {
        let playlist = try parse(text)
        return try XCTUnwrap(playlist.multivariantPlaylist, "Not a multivariant playlist: \(playlist)")
    }

    private func assertMalformed(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(text), file: file, line: line) { error in
            guard let mediaError = error as? TotusMediaError, case .malformed = mediaError else {
                XCTFail("Expected malformed, got \(error)", file: file, line: line)
                return
            }
        }
    }

    private func assertUnsupported(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(text), file: file, line: line) { error in
            guard let mediaError = error as? TotusMediaError, case .unsupported = mediaError else {
                XCTFail("Expected unsupported, got \(error)", file: file, line: line)
                return
            }
        }
    }

    private func assertProtected(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(text), file: file, line: line) { error in
            guard let mediaError = error as? TotusMediaError, case .protectedContent = mediaError else {
                XCTFail("Expected protectedContent, got \(error)", file: file, line: line)
                return
            }
        }
    }
}

private extension TotusHLSPlaylist {
    var mediaPlaylist: TotusMediaPlaylist? {
        guard case let .media(playlist) = self else { return nil }
        return playlist
    }

    var multivariantPlaylist: TotusHLSMasterPlaylist? {
        guard case let .master(playlist) = self else { return nil }
        return playlist
    }
}
