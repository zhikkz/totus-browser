// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import AVFoundation
import XCTest

@testable import Client

final class TotusMediaTaskTests: XCTestCase {
    private static let site = URL(string: "https://media.example.com/show/")!
    private var directory = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusMediaTaskTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    // MARK: - Runner

    func testTransportStreamPlaylist_becomesAnMP4InDownloads() async throws {
        let files = [
            "index.m3u8": Data(Self.mediaPlaylist(["a.ts", "b.ts"]).utf8),
            "a.ts": TotusMediaFixtures.h264First,
            "b.ts": TotusMediaFixtures.h264Second,
        ]
        let progress = TotusProgressRecorder()

        let file = try await runner(files).run(task(source: "index.m3u8")) { progress.record($0, $1) }

        XCTAssertEqual(file, directory.appendingPathComponent("Downloads/Show.mp4"))
        XCTAssertEqual(progress.last?.completed, 2)
        XCTAssertEqual(progress.last?.total, 2)
        let asset = AVURLAsset(url: file)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(audios.count, 1)
    }

    func testSeparateAudio_isPutTogetherWithTheChosenVideo() async throws {
        let multivariant = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",DEFAULT=YES,URI="audio.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=90000,RESOLUTION=128x128,AUDIO="aud"
        big.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=20000,RESOLUTION=64x64,AUDIO="aud"
        video.m3u8
        """
        let files = [
            "master.m3u8": Data(multivariant.utf8),
            "video.m3u8": Data(Self.mediaPlaylist(["v0.m4s", "v1.m4s"], map: "vinit.mp4").utf8),
            "audio.m3u8": Data(Self.mediaPlaylist(["a0.m4s", "a1.m4s"], map: "ainit.mp4").utf8),
            "vinit.mp4": TotusMediaFixtures.fragmentedVideoInit,
            "v0.m4s": TotusMediaFixtures.fragmentedVideo,
            "v1.m4s": TotusMediaFixtures.fragmentedVideoSecond,
            "ainit.mp4": TotusMediaFixtures.fragmentedAudioInit,
            "a0.m4s": TotusMediaFixtures.fragmentedAudio,
            "a1.m4s": TotusMediaFixtures.fragmentedAudioSecond,
        ]
        let option = TotusMediaOption(width: 64, height: 64, bandwidth: 20_000, hasSeparateAudio: true)
        let progress = TotusProgressRecorder()

        let file = try await runner(files).run(task(source: "master.m3u8", option: option)) { progress.record($0, $1) }

        XCTAssertEqual(file.pathExtension, "mp4")
        XCTAssertEqual(progress.last?.completed, 4)
        let asset = AVURLAsset(url: file)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(audios.count, 1)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.0, accuracy: 0.2)
    }

    func testCombiner_writesTheVideoOfOneFileAndTheAudioOfAnotherIntoOne() async throws {
        let video = directory.appendingPathComponent("video.mp4")
        let audio = directory.appendingPathComponent("audio.mp4")
        try (TotusMediaFixtures.fragmentedVideoInit + TotusMediaFixtures.fragmentedVideo
             + TotusMediaFixtures.fragmentedVideoSecond).write(to: video)
        try (TotusMediaFixtures.fragmentedAudioInit + TotusMediaFixtures.fragmentedAudio
             + TotusMediaFixtures.fragmentedAudioSecond).write(to: audio)
        let output = directory.appendingPathComponent("joined.mp4")

        try await TotusMP4Combiner.combine(video: video, audio: audio, into: output)

        let asset = AVURLAsset(url: output)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videos.count, 1)
        XCTAssertEqual(audios.count, 1)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.0, accuracy: 0.2)
    }

    func testCodecsAnMP4CannotHold_areKeptAsOneTSFile() async throws {
        var stream = TotusTestTransportStream()
        stream.addTables(streams: [(0x1B, 0x100), (0x03, 0x101)])
        let files = [
            "index.m3u8": Data(Self.mediaPlaylist(["a.ts", "b.ts"]).utf8),
            "a.ts": stream.data,
            "b.ts": stream.data,
        ]

        let file = try await runner(files).run(task(source: "index.m3u8")) { _, _ in }

        XCTAssertEqual(file.lastPathComponent, "Show.ts")
        XCTAssertEqual(try Data(contentsOf: file), stream.data + stream.data)
    }

    func testAVersionNoLongerOffered_failsTheTask() async throws {
        let multivariant = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=90000,RESOLUTION=128x128
        big.m3u8
        """
        let option = TotusMediaOption(width: 64, height: 64, bandwidth: 20_000, hasSeparateAudio: false)

        let withoutTheVersion = runner(["master.m3u8": Data(multivariant.utf8)])

        do {
            _ = try await withoutTheVersion.run(task(source: "master.m3u8", option: option)) { _, _ in }
            XCTFail("The 64×64 version is gone")
        } catch {
            XCTAssertEqual(error as? TotusMediaError, .unsupported("the chosen version is no longer offered"))
        }
    }

    func testUniqueFile_numbersTakenNames() throws {
        let downloads = directory.appendingPathComponent("Downloads", isDirectory: true)
        let first = try TotusMediaTaskRunner.uniqueFile(named: "Show", extension: "mp4", in: downloads)
        try Data().write(to: first)

        let second = try TotusMediaTaskRunner.uniqueFile(named: "Show", extension: "mp4", in: downloads)

        XCTAssertEqual(first.lastPathComponent, "Show.mp4")
        XCTAssertEqual(second.lastPathComponent, "Show (1).mp4")
    }

    // MARK: - Task and store

    func testName_comesFromTheTitleOrTheSourceWithoutCharactersFilesCannotHave() {
        XCTAssertEqual(TotusMediaTask.name(title: " A/B: part 1? ", source: Self.site), "A_B_ part 1_")
        XCTAssertEqual(TotusMediaTask.name(title: "", source: URL(string: "https://example.com/v/clip.m3u8")!), "clip")
        XCTAssertEqual(TotusMediaTask.name(title: "...", source: URL(string: "https://example.com/")!), "video")
    }

    func testStore_keepsAllButPrivateTasksAndRemovesOtherFolders() throws {
        let store = TotusMediaTaskStore(directory: directory.appendingPathComponent("MediaDownloads"))
        var kept = task(source: "index.m3u8")
        kept.phase = .paused
        kept.completedSegments = 3
        kept.totalSegments = 9
        let hidden = task(source: "index.m3u8", isPrivate: true)
        _ = try store.makeFolder(of: kept.id)
        _ = try store.makeFolder(of: hidden.id)

        try store.save([kept, hidden])
        let loaded = try store.load()
        store.removeFolders(except: Set(loaded.map(\.id)))

        XCTAssertEqual(loaded, [kept])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.folder(of: kept.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(of: hidden.id).path))
        let backup = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(backup.isExcludedFromBackup, true)
    }

    func testStore_refusesANewerList() throws {
        let store = TotusMediaTaskStore(directory: directory)
        try Data(#"{"version": 2, "tasks": []}"#.utf8).write(to: store.fileURL)

        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? TotusMediaTaskStoreError, .newerVersion(2))
        }
        XCTAssertEqual(try TotusMediaTaskStore(directory: directory.appendingPathComponent("none")).load(), [])
    }

    // MARK: - Helpers

    private static func mediaPlaylist(_ segments: [String], map: String? = nil) -> String {
        var lines = ["#EXTM3U", "#EXT-X-TARGETDURATION:2"]
        if let map {
            lines.append("#EXT-X-MAP:URI=\"\(map)\"")
        }
        for segment in segments {
            lines += ["#EXTINF:1.0,", segment]
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n")
    }

    private func task(source: String,
                      option: TotusMediaOption = TotusMediaOption(width: nil,
                                                                  height: nil,
                                                                  bandwidth: 0,
                                                                  hasSeparateAudio: false),
                      isPrivate: Bool = false) -> TotusMediaTask {
        TotusMediaTask(created: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .hls,
                       source: Self.site.appendingPathComponent(source),
                       option: option,
                       page: URL(string: "https://example.com/watch"),
                       name: "Show",
                       profileID: nil,
                       isPrivate: isPrivate,
                       customUserAgent: nil)
    }

    private func runner(_ files: [String: Data]) -> TotusMediaTaskRunner {
        let byURL = Dictionary(uniqueKeysWithValues: files.map { (Self.site.appendingPathComponent($0.key), $0.value) })
        let fetcher = TotusFixtureFetcher(files: byURL)
        return TotusMediaTaskRunner(read: { try await fetcher.data(for: TotusMediaResource(url: $0)) },
                                    fetcher: fetcher,
                                    folder: directory.appendingPathComponent("task", isDirectory: true),
                                    downloads: directory.appendingPathComponent("Downloads", isDirectory: true))
    }
}

private struct TotusFixtureFetcher: TotusSegmentFetching {
    let files: [URL: Data]

    func data(for resource: TotusMediaResource) async throws -> Data {
        guard let data = files[resource.url] else { throw URLError(.fileDoesNotExist) }
        return data
    }
}

private final class TotusProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(completed: Int, total: Int)] = []

    var last: (completed: Int, total: Int)? {
        lock.withLock { values.last }
    }

    func record(_ completed: Int, _ total: Int) {
        lock.withLock { values.append((completed, total)) }
    }
}
