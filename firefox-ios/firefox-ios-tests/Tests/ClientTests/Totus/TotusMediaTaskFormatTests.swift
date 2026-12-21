// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import XCTest

@testable import Client

@MainActor
final class TotusMediaTaskFormatTests: XCTestCase {
    private static let stream = URL(string: "https://media.example.com/show/index.m3u8")!
    private static let option = TotusMediaOption(width: 1280, height: 720, bandwidth: 2_000_000, hasSeparateAudio: false)

    func testATaskFromTheVideoList_keepsTheTabsProfileAndUserAgent() throws {
        let profileID = UUID()
        let context = TotusTabRequestContext(profileID: profileID,
                                             isPrivate: true,
                                             cookieStore: nil,
                                             userAgent: .tab(customUserAgent: "Desktop UA"),
                                             page: nil)
        let candidate = TotusMediaCandidate(url: Self.stream, kind: .hls, mimeType: nil, isFromMainFrame: true)

        let task = try XCTUnwrap(TotusMediaTask(candidate: candidate,
                                                option: Self.option,
                                                page: URL(string: "https://example.com/watch"),
                                                title: " A: Show ",
                                                context: context))

        XCTAssertEqual(task.kind, .hls)
        XCTAssertEqual(task.source, Self.stream)
        XCTAssertEqual(task.option, Self.option)
        XCTAssertEqual(task.page, URL(string: "https://example.com/watch"))
        XCTAssertEqual(task.name, "A_ Show")
        XCTAssertEqual(task.profileID, profileID)
        XCTAssertTrue(task.isPrivate)
        XCTAssertEqual(task.customUserAgent, "Desktop UA")
        XCTAssertEqual(task.phase, .waiting)
        let file = TotusMediaCandidate(url: Self.stream, kind: .file, mimeType: "video/mp4", isFromMainFrame: true)
        XCTAssertNil(TotusMediaTask(candidate: file, option: Self.option, page: nil, title: nil, context: context))
    }

    func testStatusProgressAndAction_followThePhase() {
        var item = task()
        XCTAssertEqual(TotusMediaTaskFormat.status(of: item), TotusStrings.Media.taskWaiting)
        XCTAssertEqual(TotusMediaTaskFormat.primaryAction(of: item), .pause)
        XCTAssertNil(TotusMediaTaskFormat.progress(of: item))

        item.phase = .downloading
        item.completedSegments = 3
        item.totalSegments = 12
        XCTAssertEqual(TotusMediaTaskFormat.status(of: item),
                       String(format: TotusStrings.Media.taskDownloading, 3, 12))
        XCTAssertEqual(TotusMediaTaskFormat.progress(of: item), 0.25)
        XCTAssertEqual(TotusMediaTaskFormat.primaryAction(of: item), .pause)

        item.phase = .paused
        XCTAssertEqual(TotusMediaTaskFormat.primaryAction(of: item), .resume)
        XCTAssertEqual(TotusMediaTaskFormat.progress(of: item), 0.25)

        item.phase = .joining
        XCTAssertNil(TotusMediaTaskFormat.primaryAction(of: item))
        XCTAssertEqual(TotusMediaTaskFormat.progress(of: item), 1)

        item.phase = .failed("offline")
        XCTAssertEqual(TotusMediaTaskFormat.primaryAction(of: item), .retry)
        XCTAssertTrue(TotusMediaTaskFormat.isProblem(item))
        XCTAssertTrue(TotusMediaTaskFormat.status(of: item).contains("offline"))

        item.phase = .protected("FairPlay")
        XCTAssertNil(TotusMediaTaskFormat.primaryAction(of: item))
        XCTAssertEqual(TotusMediaTaskFormat.status(of: item), TotusStrings.Media.protected)
    }

    func testAPrivateTask_saysSo() {
        let item = task(isPrivate: true)

        XCTAssertEqual(TotusMediaTaskFormat.status(of: item),
                       "\(TotusStrings.Media.taskWaiting) · \(TotusStrings.Media.taskPrivate)")
    }

    func testFailureReasons_areReadable() {
        let gone = TotusMediaDownloads.failureReason(TotusMediaDownloads.AppError.profileGone)
        let status = TotusMediaDownloads.failureReason(TotusTabSegmentFetcher.Error.status(404))
        let segment = TotusMediaDownloads.failureReason(
            TotusSegmentDownloader.Error.failed(segment: 4, attempts: 3, reason: "timed out")
        )

        XCTAssertEqual(gone, TotusStrings.Media.failedProfileGone)
        XCTAssertTrue(status.contains("404"))
        XCTAssertTrue(segment.contains("5") && segment.contains("timed out"), "Segments count from 1")
        XCTAssertEqual(TotusMediaDownloads.phase(for: URLError(.notConnectedToInternet)),
                       .failed(URLError(.notConnectedToInternet).localizedDescription))
    }

    func testTheNotice_showsOnce() {
        let prefs = MockProfilePrefs()

        XCTAssertTrue(TotusMediaNotice.isNeeded(prefs: prefs))
        TotusMediaNotice.markShown(prefs: prefs)
        XCTAssertFalse(TotusMediaNotice.isNeeded(prefs: prefs))
    }

    func testThePlayer_playsOnlyLocalFilesAVPlayerReads() {
        XCTAssertTrue(TotusVideoPlayerViewController.canPlay(URL(fileURLWithPath: "/tmp/Show.mp4")))
        XCTAssertTrue(TotusVideoPlayerViewController.canPlay(URL(fileURLWithPath: "/tmp/Show.MOV")))
        XCTAssertFalse(TotusVideoPlayerViewController.canPlay(URL(fileURLWithPath: "/tmp/Show.ts")))
        XCTAssertFalse(TotusVideoPlayerViewController.canPlay(URL(string: "https://example.com/Show.mp4")!))
    }

    private func task(isPrivate: Bool = false) -> TotusMediaTask {
        TotusMediaTask(kind: .hls,
                       source: Self.stream,
                       option: Self.option,
                       page: nil,
                       name: "Show",
                       profileID: nil,
                       isPrivate: isPrivate,
                       customUserAgent: nil)
    }
}
