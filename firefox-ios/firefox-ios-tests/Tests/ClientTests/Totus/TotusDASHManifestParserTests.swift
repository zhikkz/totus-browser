// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusDASHManifestParserTests: XCTestCase {
    private let manifestAddress = "https://media.example.com/vod/movie/manifest.mpd"
    private let widevine = "urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"

    // MARK: - SegmentTemplate

    func testParse_aSegmentTemplateWithADuration_padsNumbersAndShortensTheLastSegment() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" profiles="urn:mpeg:dash:profile:isoff-live:2011"
             type="static" mediaPresentationDuration="PT10S" minBufferTime="PT2S">
          <Period id="main">
            <AdaptationSet contentType="video" mimeType="video/mp4" segmentAlignment="true">
              <Representation id="v1" bandwidth="800000" width="1280" height="720" codecs="avc1.4d401f">
                <SegmentTemplate media="v1/seg-$Number%05d$.m4s" initialization="v1/init.mp4"
                                 startNumber="5" timescale="1000" duration="4000"/>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let representation = try findRepresentation("v1", in: manifest)
        let segments = representation.playlist.segments
        let expectedURLs = [
            "https://media.example.com/vod/movie/v1/seg-00005.m4s",
            "https://media.example.com/vod/movie/v1/seg-00006.m4s",
            "https://media.example.com/vod/movie/v1/seg-00007.m4s"
        ]
        XCTAssertEqual(segmentURLs(of: representation), expectedURLs)
        XCTAssertEqual(segments.map(\.duration), [4, 4, 2])
        XCTAssertEqual(segments.map(\.sequence), [5, 6, 7])
        XCTAssertEqual(segments.map(\.resource.byteRange), [nil, nil, nil])
        let initializations = segments.compactMap { $0.initialization?.url.absoluteString }
        XCTAssertEqual(initializations, Array(repeating: "https://media.example.com/vod/movie/v1/init.mp4", count: 3))
        XCTAssertNil(segments.first?.initialization?.byteRange)
        XCTAssertTrue(representation.playlist.isComplete)
        XCTAssertEqual(representation.playlist.duration, 10)
        XCTAssertEqual(manifest.duration, 10)
    }

    func testParse_aSegmentTemplateOnTheAdaptationSet_isInheritedByEveryRepresentation() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT6S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <SegmentTemplate media="$RepresentationID$/$Bandwidth$/segment-$Number$.m4s?token=a$$b"
                               initialization="$RepresentationID$/init.mp4" duration="2"/>
              <Representation id="720p" bandwidth="2000000"/>
              <Representation id="1080p" bandwidth="4500000">
                <SegmentTemplate startNumber="10"/>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let small = try findRepresentation("720p", in: manifest)
        XCTAssertEqual(segmentURLs(of: small), [
            "https://media.example.com/vod/movie/720p/2000000/segment-1.m4s?token=a$b",
            "https://media.example.com/vod/movie/720p/2000000/segment-2.m4s?token=a$b",
            "https://media.example.com/vod/movie/720p/2000000/segment-3.m4s?token=a$b"
        ])
        XCTAssertEqual(small.playlist.segments.map(\.sequence), [1, 2, 3])
        XCTAssertEqual(
            small.playlist.segments.first?.initialization?.url.absoluteString,
            "https://media.example.com/vod/movie/720p/init.mp4"
        )

        let large = try findRepresentation("1080p", in: manifest)
        XCTAssertEqual(segmentURLs(of: large), [
            "https://media.example.com/vod/movie/1080p/4500000/segment-10.m4s?token=a$b",
            "https://media.example.com/vod/movie/1080p/4500000/segment-11.m4s?token=a$b",
            "https://media.example.com/vod/movie/1080p/4500000/segment-12.m4s?token=a$b"
        ])
        XCTAssertEqual(large.playlist.segments.map(\.sequence), [10, 11, 12])
        XCTAssertEqual(large.playlist.segments.map(\.duration), [2, 2, 2])
        XCTAssertEqual(
            large.playlist.segments.last?.initialization?.url.absoluteString,
            "https://media.example.com/vod/movie/1080p/init.mp4"
        )
    }

    func testParse_aSegmentTimeline_expandsRepeatsExplicitStartsAndRepeatsUntilThePeriodEnd() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT20S">
          <Period>
            <AdaptationSet contentType="audio" mimeType="audio/mp4" lang="en">
              <Representation id="aac" bandwidth="128000" codecs="mp4a.40.2">
                <SegmentTemplate timescale="1000" media="aac/$Time$.m4s" initialization="aac/init.mp4">
                  <SegmentTimeline>
                    <S t="0" d="4000" r="1"/>
                    <S d="2000" r="1"/>
                    <S t="12000" d="4000" r="-1"/>
                  </SegmentTimeline>
                </SegmentTemplate>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let representation = try findRepresentation("aac", in: manifest)
        let segments = representation.playlist.segments
        XCTAssertEqual(segmentURLs(of: representation), [
            "https://media.example.com/vod/movie/aac/0.m4s",
            "https://media.example.com/vod/movie/aac/4000.m4s",
            "https://media.example.com/vod/movie/aac/8000.m4s",
            "https://media.example.com/vod/movie/aac/10000.m4s",
            "https://media.example.com/vod/movie/aac/12000.m4s",
            "https://media.example.com/vod/movie/aac/16000.m4s"
        ])
        XCTAssertEqual(segments.map(\.duration), [4, 4, 2, 2, 4, 4])
        XCTAssertEqual(segments.map(\.sequence), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(representation.playlist.duration, 20)
    }

    func testParse_aTimelineRepeatWithoutEnd_stopsAtTheNextExplicitStart() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT9S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <Representation id="v" bandwidth="1000000">
                <SegmentTemplate timescale="1000" startNumber="0" media="$Number$-$Time%08d$.m4s">
                  <SegmentTimeline>
                    <S t="0" d="2000" r="-1"/>
                    <S t="6000" d="1000" r="2"/>
                  </SegmentTimeline>
                </SegmentTemplate>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let representation = try findRepresentation("v", in: manifest)
        XCTAssertEqual(segmentURLs(of: representation), [
            "https://media.example.com/vod/movie/0-00000000.m4s",
            "https://media.example.com/vod/movie/1-00002000.m4s",
            "https://media.example.com/vod/movie/2-00004000.m4s",
            "https://media.example.com/vod/movie/3-00006000.m4s",
            "https://media.example.com/vod/movie/4-00007000.m4s",
            "https://media.example.com/vod/movie/5-00008000.m4s"
        ])
        XCTAssertEqual(representation.playlist.segments.map(\.duration), [2, 2, 2, 1, 1, 1])
        XCTAssertEqual(representation.playlist.segments.map(\.sequence), [0, 1, 2, 3, 4, 5])
    }

    func testParse_aTimelineRepeatWithAPresentationTimeOffset_endsAtTheOffsetPeriodEnd() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT6S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <Representation id="v" bandwidth="1000000">
                <SegmentTemplate timescale="90000" presentationTimeOffset="900000" media="$Time$.m4s">
                  <SegmentTimeline>
                    <S t="900000" d="180000" r="-1"/>
                  </SegmentTimeline>
                </SegmentTemplate>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let representation = try findRepresentation("v", in: try parse(xml))

        XCTAssertEqual(segmentURLs(of: representation), [
            "https://media.example.com/vod/movie/900000.m4s",
            "https://media.example.com/vod/movie/1080000.m4s",
            "https://media.example.com/vod/movie/1260000.m4s"
        ])
        XCTAssertEqual(representation.playlist.segments.map(\.duration), [2, 2, 2])
    }

    // MARK: - BaseURL

    func testParse_baseURLsAtEveryLevel_resolveAgainstTheirParent() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011">
          <BaseURL>https://cdn.example.com/content/</BaseURL>
          <Period duration="PT4S">
            <BaseURL>period-1/</BaseURL>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <BaseURL>video/</BaseURL>
              <Representation id="720p" bandwidth="2000000">
                <BaseURL>720p/</BaseURL>
                <SegmentTemplate media="segment-$Number$.m4s" initialization="init.mp4" duration="2"/>
              </Representation>
            </AdaptationSet>
            <AdaptationSet contentType="audio" mimeType="audio/mp4">
              <Representation id="audio" bandwidth="128000">
                <BaseURL>https://audio.example.net/aac/</BaseURL>
                <SegmentTemplate media="segment-$Number$.m4s" duration="2"/>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let video = try findRepresentation("720p", in: manifest)
        XCTAssertEqual(segmentURLs(of: video), [
            "https://cdn.example.com/content/period-1/video/720p/segment-1.m4s",
            "https://cdn.example.com/content/period-1/video/720p/segment-2.m4s"
        ])
        XCTAssertEqual(
            video.playlist.segments.first?.initialization?.url.absoluteString,
            "https://cdn.example.com/content/period-1/video/720p/init.mp4"
        )
        let audio = try findRepresentation("audio", in: manifest)
        XCTAssertEqual(segmentURLs(of: audio), [
            "https://audio.example.net/aac/segment-1.m4s",
            "https://audio.example.net/aac/segment-2.m4s"
        ])
        XCTAssertNil(audio.playlist.segments.first?.initialization)
        XCTAssertEqual(manifest.duration, 4, "Without mediaPresentationDuration, the last period's end")
    }

    func testParse_relativeBaseURLs_resolveAgainstTheManifestURL() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT12S">
          <Period>
            <BaseURL>../shared/</BaseURL>
            <AdaptationSet mimeType="audio/mp4">
              <Representation id="audio" bandwidth="64000">
                <BaseURL>
                  audio/track.mp4
                </BaseURL>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let representation = try findRepresentation("audio", in: try parse(xml))

        XCTAssertEqual(segmentURLs(of: representation), ["https://media.example.com/vod/shared/audio/track.mp4"])
        XCTAssertEqual(representation.playlist.segments.map(\.duration), [12])
    }

    // MARK: - SegmentList and SegmentBase

    func testParse_aSegmentList_readsTheInitializationAndMediaRanges() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT12S">
          <Period>
            <AdaptationSet contentType="audio" mimeType="audio/mp4">
              <Representation id="aac" bandwidth="128000">
                <BaseURL>audio/track.mp4</BaseURL>
                <SegmentList timescale="1000" duration="4000">
                  <Initialization range="0-861"/>
                  <SegmentURL mediaRange="862-40861"/>
                  <SegmentURL mediaRange="40862-80861"/>
                  <SegmentURL media="tail.m4s"/>
                </SegmentList>
              </Representation>
              <Representation id="aac-low" bandwidth="64000">
                <SegmentList duration="6" startNumber="3">
                  <Initialization sourceURL="low/init.mp4" range="0-599"/>
                  <SegmentURL media="low/a.m4s" mediaRange="600-1599"/>
                  <SegmentURL media="low/b.m4s"/>
                </SegmentList>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let main = try findRepresentation("aac", in: manifest)
        XCTAssertEqual(segmentURLs(of: main), [
            "https://media.example.com/vod/movie/audio/track.mp4",
            "https://media.example.com/vod/movie/audio/track.mp4",
            "https://media.example.com/vod/movie/audio/tail.m4s"
        ])
        XCTAssertEqual(main.playlist.segments.map(\.resource.byteRange), [
            TotusByteRange(offset: 862, length: 40_000),
            TotusByteRange(offset: 40_862, length: 40_000),
            nil
        ])
        let mainInitialization = try XCTUnwrap(main.playlist.segments.first?.initialization)
        XCTAssertEqual(mainInitialization.url.absoluteString, "https://media.example.com/vod/movie/audio/track.mp4")
        XCTAssertEqual(mainInitialization.byteRange, TotusByteRange(offset: 0, length: 862))
        XCTAssertEqual(main.playlist.segments.map(\.duration), [4, 4, 4])
        XCTAssertEqual(main.playlist.segments.map(\.sequence), [1, 2, 3])

        let low = try findRepresentation("aac-low", in: manifest)
        XCTAssertEqual(segmentURLs(of: low), [
            "https://media.example.com/vod/movie/low/a.m4s",
            "https://media.example.com/vod/movie/low/b.m4s"
        ])
        XCTAssertEqual(low.playlist.segments.map(\.resource.byteRange), [TotusByteRange(offset: 600, length: 1_000), nil])
        let lowInitialization = try XCTUnwrap(low.playlist.segments.last?.initialization)
        XCTAssertEqual(lowInitialization.url.absoluteString, "https://media.example.com/vod/movie/low/init.mp4")
        XCTAssertEqual(lowInitialization.byteRange, TotusByteRange(offset: 0, length: 600))
        XCTAssertEqual(low.playlist.segments.map(\.duration), [6, 6])
        XCTAssertEqual(low.playlist.segments.map(\.sequence), [3, 4])
    }

    func testParse_aSegmentBase_isOneFileForTheWholePeriod() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" profiles="urn:mpeg:dash:profile:isoff-on-demand:2011"
             mediaPresentationDuration="PT1M30.5S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <Representation id="720p" bandwidth="2400000" width="1280" height="720">
                <BaseURL>video-720.mp4</BaseURL>
                <SegmentBase indexRange="800-1999">
                  <Initialization range="0-799"/>
                </SegmentBase>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let representation = try findRepresentation("720p", in: try parse(xml))

        let segment = try XCTUnwrap(representation.playlist.segments.first)
        XCTAssertEqual(representation.playlist.segments.count, 1)
        XCTAssertEqual(segment.resource.url.absoluteString, "https://media.example.com/vod/movie/video-720.mp4")
        XCTAssertNil(segment.resource.byteRange)
        XCTAssertNil(segment.initialization)
        XCTAssertEqual(segment.duration, 90.5)
        XCTAssertEqual(segment.sequence, 0)
        XCTAssertTrue(representation.playlist.isComplete)
    }

    func testParse_aSegmentBaseWithItsInitializationInAnotherFile_keepsTheInitialization() throws {
        let xml = singleRepresentation("""
        <Representation id="v" bandwidth="1000000">
          <BaseURL>video.mp4</BaseURL>
          <SegmentBase indexRange="0-999"><Initialization sourceURL="video-init.mp4" range="0-799"/></SegmentBase>
        </Representation>
        """)

        let representation = try findRepresentation("v", in: try parse(xml))

        let segment = try XCTUnwrap(representation.playlist.segments.first)
        XCTAssertEqual(representation.playlist.segments.count, 1)
        XCTAssertEqual(segment.resource.url.absoluteString, "https://media.example.com/vod/movie/video.mp4")
        let initialization = try XCTUnwrap(segment.initialization)
        XCTAssertEqual(initialization.url.absoluteString, "https://media.example.com/vod/movie/video-init.mp4")
        XCTAssertEqual(initialization.byteRange, TotusByteRange(offset: 0, length: 800))
    }

    func testParse_aSegmentBaseWhoseBaseURLIsADirectory_isMalformed() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <BaseURL>https://cdn.example.com/content/</BaseURL>
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <Representation id="v" bandwidth="1000000"><SegmentBase indexRange="800-1999"/></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertMalformed(xml)
    }

    func testParse_aSegmentListWithoutMedia_usesTheManifestURLButNeverALocalFile() throws {
        let xml = singleRepresentation("""
        <Representation id="a" bandwidth="1">
          <SegmentList duration="5"><Initialization range="0-99"/><SegmentURL mediaRange="100-199"/></SegmentList>
        </Representation>
        """)
        let localManifest = try XCTUnwrap(URL(string: "file:///var/mobile/Downloads/manifest.mpd"))

        let representation = try findRepresentation("a", in: try parse(xml))

        XCTAssertEqual(segmentURLs(of: representation), [manifestAddress])
        XCTAssertEqual(representation.playlist.segments.first?.initialization?.url.absoluteString, manifestAddress)
        assertRefused(xml, as: ["unsupported"], manifestURL: localManifest)
    }

    // MARK: - Representation fields

    func testParse_contentType_comesFromTheAdaptationSetThenTheMimeTypeThenTheCodecs() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT30S">
          <Period>
            <AdaptationSet contentType="audio" lang="fr">
              <Representation id="audio-fr" bandwidth="96000" codecs="mp4a.40.2">
                <BaseURL>audio-fr.mp4</BaseURL>
              </Representation>
            </AdaptationSet>
            <AdaptationSet mimeType="video/mp4">
              <Representation id="video" bandwidth="1000000"><BaseURL>video.mp4</BaseURL></Representation>
            </AdaptationSet>
            <AdaptationSet mimeType="application/mp4" codecs="stpp.ttml.im1t" lang="en">
              <Representation id="subtitles-en" bandwidth="2000"><BaseURL>en.mp4</BaseURL></Representation>
            </AdaptationSet>
            <AdaptationSet mimeType="text/vtt" lang="de">
              <Representation id="subtitles-de" bandwidth="1000"><BaseURL>de.vtt</BaseURL></Representation>
            </AdaptationSet>
            <AdaptationSet contentType="image" mimeType="image/jpeg">
              <Representation id="thumbnails" bandwidth="10000"><BaseURL>tiles.jpg</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let representations = try XCTUnwrap(try parse(xml).periods.first?.representations)

        XCTAssertEqual(representations.map(\.id), ["audio-fr", "video", "subtitles-en", "subtitles-de", "thumbnails"])
        XCTAssertEqual(representations.map(\.contentType), [.audio, .video, .text, .text, .other])
        XCTAssertEqual(representations.map(\.language), ["fr", nil, "en", "de", nil])
        XCTAssertEqual(representations.map(\.codecs), ["mp4a.40.2", nil, "stpp.ttml.im1t", nil, nil])
        XCTAssertEqual(representations.map(\.bandwidth), [96_000, 1_000_000, 2_000, 1_000, 10_000])
    }

    func testParse_sizeMimeTypeAndCodecs_areInheritedFromTheAdaptationSet() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT4S">
          <Period>
            <AdaptationSet mimeType="video/mp4" codecs="avc1.640028" width="1920" height="1080">
              <SegmentTemplate media="$RepresentationID$/$Number$.m4s" duration="2"/>
              <Representation id="main" bandwidth="5000000"/>
              <Representation id="small" bandwidth="1000000" width="640" height="360" codecs="avc1.42c01e"/>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        let main = try findRepresentation("main", in: manifest)
        XCTAssertEqual(main.width, 1920)
        XCTAssertEqual(main.height, 1080)
        XCTAssertEqual(main.codecs, "avc1.640028")
        XCTAssertEqual(main.mimeType, "video/mp4")
        XCTAssertEqual(main.contentType, .video)
        let small = try findRepresentation("small", in: manifest)
        XCTAssertEqual(small.width, 640)
        XCTAssertEqual(small.height, 360)
        XCTAssertEqual(small.codecs, "avc1.42c01e")
        XCTAssertEqual(small.mimeType, "video/mp4")
        XCTAssertNil(small.language)
    }

    // MARK: - Periods

    func testParse_threePeriods_takeTheirTimingFromStartDurationAndThePresentationDuration() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT1M">
          <Period id="intro" duration="PT20S">
            <AdaptationSet mimeType="video/mp4">
              <Representation id="intro" bandwidth="1000000"><BaseURL>intro.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
          <Period id="main">
            <AdaptationSet mimeType="video/mp4">
              <Representation id="main" bandwidth="1000000"><BaseURL>main.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
          <Period id="credits" start="PT45S">
            <AdaptationSet mimeType="video/mp4">
              <Representation id="credits" bandwidth="1000000"><BaseURL>credits.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml)

        XCTAssertEqual(manifest.duration, 60)
        XCTAssertEqual(manifest.periods.map(\.id), ["intro", "main", "credits"])
        XCTAssertEqual(manifest.periods.map(\.start), [0, 20, 45])
        XCTAssertEqual(manifest.periods.map(\.duration), [20, 25, 15])
        let fileDurations = manifest.periods.map { $0.representations.first?.playlist.duration }
        XCTAssertEqual(fileDurations, [20, 25, 15])
    }

    // MARK: - Refusals

    func testParse_contentProtectionOnTheAdaptationSet_isProtectedContent() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" xmlns:cenc="urn:mpeg:cenc:2013" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <ContentProtection schemeIdUri="urn:mpeg:dash:mp4protection:2011" value="cenc"
                                 cenc:default_KID="10000000-1000-1000-1000-100000000001"/>
              <ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed">
                <cenc:pssh>AAAANHBzc2gAAAAA7e+LqXnWSs6jyCfc1R0h7QAAABQIARIQEAAAABAAEAAQABAAAAAAAQ==</cenc:pssh>
              </ContentProtection>
              <Representation id="v1" bandwidth="1000000">
                <SegmentTemplate media="$Number$.m4s" duration="2"/>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertError(xml, is: .protectedContent("urn:mpeg:dash:mp4protection:2011"))
    }

    func testParse_widevineOnARepresentation_isProtectedContent() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4">
              <Representation id="clear" bandwidth="500000"><BaseURL>clear.mp4</BaseURL></Representation>
              <Representation id="v1" bandwidth="1000000">
                <ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"/>
                <BaseURL>v1.mp4</BaseURL>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertError(xml, is: .protectedContent(widevine))
    }

    func testParse_aDynamicManifest_isUnsupportedLive() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="dynamic" availabilityStartTime="2026-01-01T00:00:00Z"
             minimumUpdatePeriod="PT2S" timeShiftBufferDepth="PT30S">
          <Period id="live" start="PT0S">
            <AdaptationSet mimeType="video/mp4">
              <SegmentTemplate media="$Number$.m4s" duration="2" startNumber="100"/>
              <Representation id="v" bandwidth="1000000"/>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertError(xml, is: .unsupported("live"))
        assertError(xml.replacingOccurrences(of: #"type="dynamic""#, with: #"type=" dynamic ""#), is: .unsupported("live"))
    }

    func testParse_drmSignsOutsideAContentProtection_areProtectedContent() {
        let keyID = #"cenc:default_KID="10000000-1000-1000-1000-100000000001""#
        assertError(adaptationSet("", attributes: keyID), is: .protectedContent("default_KID"))
        assertError(adaptationSet("<cenc:pssh>AAAANHBzc2gAAAAA</cenc:pssh>"), is: .protectedContent("pssh"))
        assertError(adaptationSet("<mspr:pro>AAAA</mspr:pro>"), is: .protectedContent("pro"))
        assertError(
            adaptationSet(#"<SupplementalProperty schemeIdUri="urn:mpeg:dash:mp4protection:2011" value="cenc"/>"#),
            is: .protectedContent("urn:mpeg:dash:mp4protection:2011")
        )
        assertError(
            adaptationSet("""
            <EssentialProperty schemeIdUri="urn:mpeg:dash:sea:2012">
              <sea:SegmentEncryption schemeIdUri="urn:mpeg:dash:sea:aes128-cbc:2013"/>
            </EssentialProperty>
            """),
            is: .protectedContent("urn:mpeg:dash:sea:2012")
        )
    }

    func testParse_contentProtectionInAContentComponentOrOnTheMPD_isProtectedContent() {
        let playReady = "urn:uuid:9a04f079-9840-4286-ab92-e65be0885f95"
        let inComponent = adaptationSet("""
        <ContentComponent id="1" contentType="video">
          <ContentProtection schemeIdUri="\(playReady)"/>
        </ContentComponent>
        """)
        let onTheMPD = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <ContentProtection schemeIdUri="\(playReady)"/>
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <Representation id="v" bandwidth="1000000"><BaseURL>v.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertError(inComponent, is: .protectedContent(playReady))
        assertError(onTheMPD, is: .protectedContent(playReady))
    }

    func testParse_entityDeclarations_areRefusedRatherThanExpanded() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE MPD [
          <!ENTITY drm "<ContentProtection schemeIdUri='urn:mpeg:dash:mp4protection:2011'/>">
          <!ENTITY local SYSTEM "file:///etc/hosts">
        ]>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet mimeType="video/mp4">
              &drm;
              <Representation id="v" bandwidth="1000000"><BaseURL>v&local;.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertRefused(xml, as: ["malformed", "protectedContent"])
    }

    func testParse_anXLinkToARemotePeriod_isUnsupported() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" xmlns:xlink="http://www.w3.org/1999/xlink"
             mediaPresentationDuration="PT10S">
          <Period xlink:href="https://ads.example.com/period.xml" xlink:actuate="onLoad"/>
        </MPD>
        """

        assertRefused(xml, as: ["unsupported"])
    }

    func testParse_textThatIsNotAnMPD_isNotAPlaylist() {
        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head><meta charset="utf-8"><title>Video</title></head>
        <body><p>Not here.<br></p></body>
        </html>
        """
        let smoothStreaming = """
        <?xml version="1.0" encoding="UTF-8"?>
        <SmoothStreamingMedia MajorVersion="2" MinorVersion="2" Duration="0"/>
        """
        let hls = "#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4.0,\nsegment0.ts\n"

        assertError(html, is: .notAPlaylist)
        assertError(smoothStreaming, is: .notAPlaylist)
        assertError(hls, is: .notAPlaylist)
        assertError("", is: .notAPlaylist)
    }

    func testParse_brokenXML_isMalformed() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet mimeType="video/mp4">
          </Period>
        </MPD>
        """

        assertMalformed(xml)
    }

    func testParse_aRepresentationWithoutBandwidth_isMalformed() {
        assertMalformed(singleRepresentation("""
        <Representation id="v1"><BaseURL>v1.mp4</BaseURL></Representation>
        """))
    }

    func testParse_invalidByteRangesAndTemplates_areMalformed() {
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"><SegmentList><SegmentURL mediaRange="100-50"/></SegmentList></Representation>
        """))
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"><SegmentList><SegmentURL mediaRange="start-end"/></SegmentList></Representation>
        """))
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"><SegmentTemplate media="$Name$.m4s" duration="2"/></Representation>
        """))
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"><SegmentTemplate media="$Number%0x$.m4s" duration="2"/></Representation>
        """))
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"><SegmentTemplate media="$Number$.m4s"/></Representation>
        """))
        assertMalformed(singleRepresentation("""
        <Representation id="a" bandwidth="1"/>
        """))
    }

    func testParse_absurdSegmentCounts_areMalformed() {
        let longTemplate = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="P30D">
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <Representation id="v" bandwidth="1"><SegmentTemplate media="$Number$.m4s" duration="1"/></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """
        let longTimeline = singleRepresentation("""
        <Representation id="v" bandwidth="1">
          <SegmentTemplate media="$Time$.m4s"><SegmentTimeline><S d="1" r="1000000000"/></SegmentTimeline></SegmentTemplate>
        </Representation>
        """)

        assertMalformed(longTemplate)
        assertMalformed(longTimeline)
    }

    func testParse_moreSegmentsInAllRepresentationsThanTheLimit_isMalformed() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <SegmentTemplate media="$RepresentationID$/$Number$.m4s" duration="2"/>
              <Representation id="a" bandwidth="1"/>
              <Representation id="b" bandwidth="2"/>
              <Representation id="c" bandwidth="3"/>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        let manifest = try parse(xml, segmentLimit: 15)

        XCTAssertEqual(manifest.periods.first?.representations.map { $0.playlist.segments.count }, [5, 5, 5])
        assertRefused(xml, as: ["malformed"], segmentLimit: 14)
        XCTAssertGreaterThan(TotusDASHManifestParser.maximumTotalSegmentCount, TotusDASHManifestParser.maximumSegmentCount)
    }

    func testParse_aDurationBeyondTheIntegerLimit_isMalformed() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="P999999999999D">
          <Period>
            <AdaptationSet mimeType="video/mp4">
              <Representation id="v" bandwidth="1000000"><BaseURL>v.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

        assertMalformed(xml)
    }

    // MARK: - TotusISO8601Duration

    func testSeconds_readsDaysHoursMinutesAndFractionalSeconds() {
        XCTAssertEqual(TotusISO8601Duration.seconds("PT1H2M3.5S"), 3_723.5)
        XCTAssertEqual(TotusISO8601Duration.seconds("PT0S"), 0)
        XCTAssertEqual(TotusISO8601Duration.seconds("P1DT2H"), 93_600)
        XCTAssertEqual(TotusISO8601Duration.seconds("PT90S"), 90)
        XCTAssertEqual(TotusISO8601Duration.seconds("PT1M30.5S"), 90.5)
        XCTAssertEqual(TotusISO8601Duration.seconds(" PT2S\n"), 2)
    }

    func testSeconds_refusesYearsMonthsAndGarbage() {
        XCTAssertNil(TotusISO8601Duration.seconds("P1Y"))
        XCTAssertNil(TotusISO8601Duration.seconds("P2M"))
        XCTAssertNil(TotusISO8601Duration.seconds("P1Y2M3DT4H"))
        XCTAssertNil(TotusISO8601Duration.seconds("PT"))
        XCTAssertNil(TotusISO8601Duration.seconds("P"))
        XCTAssertNil(TotusISO8601Duration.seconds("P1DT"))
        XCTAssertNil(TotusISO8601Duration.seconds("PT5S1M"))
        XCTAssertNil(TotusISO8601Duration.seconds("PT1.2.3S"))
        XCTAssertNil(TotusISO8601Duration.seconds("1H"))
        XCTAssertNil(TotusISO8601Duration.seconds("ten seconds"))
        XCTAssertNil(TotusISO8601Duration.seconds(""))
    }

    // MARK: - Helpers

    private func parse(
        _ xml: String,
        manifestURL: URL? = nil,
        segmentLimit: Int = TotusDASHManifestParser.maximumTotalSegmentCount
    ) throws -> TotusDASHManifest {
        let url = try manifestURL ?? XCTUnwrap(URL(string: manifestAddress))
        return try TotusDASHManifestParser.parse(Data(xml.utf8), manifestURL: url, segmentLimit: segmentLimit)
    }

    private func findRepresentation(_ id: String, in manifest: TotusDASHManifest) throws -> TotusDASHRepresentation {
        let representations = manifest.periods.flatMap { $0.representations }
        return try XCTUnwrap(representations.first(where: { $0.id == id }), "No representation \(id)")
    }

    private func segmentURLs(of representation: TotusDASHRepresentation) -> [String] {
        representation.playlist.segments.map { $0.resource.url.absoluteString }
    }

    /// A static ten-second manifest around one Representation element.
    private func singleRepresentation(_ representation: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet mimeType="video/mp4">
              \(representation)
            </AdaptationSet>
          </Period>
        </MPD>
        """
    }

    private func assertError(
        _ xml: String,
        is expected: TotusMediaError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try parse(xml), file: file, line: line) { error in
            XCTAssertEqual(error as? TotusMediaError, expected, file: file, line: line)
        }
    }

    private func assertMalformed(_ xml: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(xml), file: file, line: line) { error in
            guard let mediaError = error as? TotusMediaError, case .malformed = mediaError else {
                XCTFail("Expected .malformed, got \(error)", file: file, line: line)
                return
            }
        }
    }

    /// A static ten-second manifest around one AdaptationSet, with the DRM namespaces declared.
    private func adaptationSet(_ content: String, attributes: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" xmlns:cenc="urn:mpeg:cenc:2013"
             xmlns:mspr="urn:microsoft:playready" xmlns:sea="urn:mpeg:dash:schema:sea:2012"
             mediaPresentationDuration="PT10S">
          <Period>
            <AdaptationSet mimeType="video/mp4" \(attributes)>
              \(content)
              <Representation id="v" bandwidth="1000000"><BaseURL>v.mp4</BaseURL></Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """
    }

    /// The case of a `TotusMediaError`, without its message.
    private func kind(of error: Error) -> String {
        guard let mediaError = error as? TotusMediaError else { return "\(error)" }
        switch mediaError {
        case .notAPlaylist: return "notAPlaylist"
        case .malformed: return "malformed"
        case .protectedContent: return "protectedContent"
        case .unsupported: return "unsupported"
        }
    }

    private func assertRefused(
        _ xml: String,
        as kinds: Set<String>,
        manifestURL: URL? = nil,
        segmentLimit: Int = TotusDASHManifestParser.maximumTotalSegmentCount,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try parse(xml, manifestURL: manifestURL, segmentLimit: segmentLimit),
            file: file,
            line: line
        ) { error in
            XCTAssertTrue(kinds.contains(kind(of: error)), "Unexpected error: \(error)", file: file, line: line)
        }
    }
}
