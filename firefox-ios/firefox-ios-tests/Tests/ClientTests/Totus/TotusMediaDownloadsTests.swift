// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

@MainActor
final class TotusMediaDownloadsTests: XCTestCase {
    private static let site = URL(string: "https://media.example.com/show/")!
    private var directory = FileManager.default.temporaryDirectory
    private var gate = TotusFetchGate()
    private let notifications = NotificationCenter()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusMediaDownloadsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        gate = TotusFetchGate()
    }

    override func tearDown() async throws {
        await gate.open()
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    func testATask_runsThenLeavesItsFileInDownloads() async throws {
        let downloads = makeDownloads()
        downloads.load()
        await gate.open()
        let announced = expectation(forNotification: .FileDidDownload, object: nil, notificationCenter: notifications)

        let finished = expectation(description: "The task's own handler hears it finished")
        downloads.add(task()) { file in
            XCTAssertEqual(file.lastPathComponent, "Show.mp4")
            finished.fulfill()
        }
        try await waitUntil { downloads.tasks.isEmpty }

        await fulfillment(of: [announced, finished], timeout: 5)
        let file = try XCTUnwrap(downloads.lastFinished)
        XCTAssertEqual(file.lastPathComponent, "Show.mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try store.load(), [])
        let left = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertEqual(left, [TotusMediaTaskStore.fileName], "The task's folder is gone")
    }

    func testPauseAndResume_carryOnFromTheDownloadedSegments() async throws {
        let downloads = makeDownloads()
        downloads.load()
        let added = task()
        downloads.add(added)
        try await waitUntil { downloads.tasks.first?.phase == .downloading }

        downloads.pause(added.id)

        XCTAssertEqual(downloads.tasks.first?.phase, .paused)
        XCTAssertEqual(try store.load().first?.phase, .paused)
        await gate.open()
        downloads.resume(added.id)
        try await waitUntil { downloads.tasks.isEmpty }
        XCTAssertNotNil(downloads.lastFinished)
    }

    func testOneTaskRunsAtATime() async throws {
        let downloads = makeDownloads()
        downloads.load()
        downloads.add(task())
        downloads.add(task())
        try await waitUntil { downloads.tasks.first?.phase == .downloading }

        XCTAssertEqual(downloads.tasks.map(\.phase), [.downloading, .waiting])
        await gate.open()
        try await waitUntil { downloads.tasks.isEmpty }
    }

    func testTheBackground_stopsTheRunningTaskUntilTheForeground() async throws {
        let downloads = makeDownloads()
        downloads.load()
        downloads.add(task())
        try await waitUntil { downloads.tasks.first?.phase == .downloading }

        downloads.setInForeground(false)

        XCTAssertEqual(downloads.tasks.first?.phase, .waiting)
        await gate.open()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(downloads.tasks.first?.phase, .waiting, "Nothing starts in the background")
        downloads.setInForeground(true)
        try await waitUntil { downloads.tasks.isEmpty }
    }

    func testLoad_restartsWhatWasRunningAndSavesNoPrivateTask() async throws {
        var interrupted = task()
        interrupted.phase = .downloading
        var paused = task()
        paused.phase = .paused
        try store.save([interrupted, paused])
        let downloads = makeDownloads()

        downloads.load()
        downloads.add(task(isPrivate: true))

        XCTAssertEqual(downloads.tasks.map(\.phase), [.downloading, .paused, .waiting])
        XCTAssertEqual(try store.load().map(\.id), [interrupted.id, paused.id])
        await gate.open()
        try await waitUntil { downloads.tasks.count == 1 }
        XCTAssertEqual(downloads.tasks.first?.id, paused.id)
    }

    func testLoad_readsTheListAgainOnceItCanBeRead() throws {
        var saved = task()
        saved.phase = .paused
        let folder = try store.makeFolder(of: saved.id)
        try FileManager.default.createDirectory(at: store.fileURL, withIntermediateDirectories: true)
        let downloads = makeDownloads()

        downloads.load()

        XCTAssertEqual(downloads.tasks, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "Nothing goes while the list cannot be read")
        try FileManager.default.removeItem(at: store.fileURL)
        try store.save([saved])
        downloads.load()
        XCTAssertEqual(downloads.tasks, [saved])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testLoad_startsOverFromADamagedList() throws {
        let folder = try store.makeFolder(of: UUID())
        try Data("damaged".utf8).write(to: store.fileURL)
        let downloads = makeDownloads()

        downloads.load()
        downloads.add(task())

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(try store.load().count, 1)
    }

    func testRemovingAProfile_deletesItsTasks() {
        let downloads = makeDownloads()
        downloads.load()
        let profileID = UUID()
        downloads.add(task(profileID: profileID))
        downloads.add(task())

        downloads.removeTasks(ofProfile: profileID)

        XCTAssertEqual(downloads.tasks.map(\.profileID), [nil])
        downloads.removeTasks(ofProfile: TotusProfile.defaultID)
        XCTAssertEqual(downloads.tasks, [])
    }

    func testFailures_canBeTriedAgainAndProtectedContentSaysSo() async throws {
        let failing = makeDownloads(files: [:])
        failing.load()
        await gate.open()
        let added = task()

        failing.add(added)
        try await waitUntil { failing.tasks.first?.isFailed == true }
        failing.resume(added.id)

        XCTAssertEqual(failing.tasks.first?.phase, .downloading)
        XCTAssertEqual(TotusMediaDownloads.phase(for: TotusMediaError.protectedContent("FairPlay")), .protected("FairPlay"))
    }

    func testDelete_removesTheTaskAndWhatItDownloaded() async throws {
        let downloads = makeDownloads()
        downloads.load()
        let added = task()
        downloads.add(added)
        try await waitUntil { downloads.tasks.first?.phase == .downloading }

        downloads.delete(added.id)

        XCTAssertEqual(downloads.tasks, [])
        await gate.open()
        try await waitUntil { !FileManager.default.fileExists(atPath: self.store.folder(of: added.id).path) }
        XCTAssertNil(downloads.lastFinished)
    }

    // MARK: - Helpers

    private var store: TotusMediaTaskStore {
        TotusMediaTaskStore(directory: directory.appendingPathComponent("MediaDownloads", isDirectory: true))
    }

    private func makeDownloads(files: [String: Data]? = nil) -> TotusMediaDownloads {
        let playlist = "#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1.0,\na.ts\n#EXTINF:1.0,\nb.ts\n#EXT-X-ENDLIST"
        let contents = files ?? [
            "index.m3u8": Data(playlist.utf8),
            "a.ts": TotusMediaFixtures.h264First,
            "b.ts": TotusMediaFixtures.h264Second,
        ]
        let fetcher = TotusGatedFetcher(
            files: Dictionary(uniqueKeysWithValues: contents.map { (Self.site.appendingPathComponent($0.key), $0.value) }),
            gate: gate
        )
        let downloadsFolder = directory.appendingPathComponent("Downloads", isDirectory: true)
        return TotusMediaDownloads(store: store, notificationCenter: notifications) { _, folder in
            let runner = TotusMediaTaskRunner(read: { try await fetcher.data(for: TotusMediaResource(url: $0)) },
                                              fetcher: fetcher,
                                              folder: folder,
                                              downloads: downloadsFolder)
            return TotusMediaDownloads.Prepared(runner: runner, finish: {})
        }
    }

    private func task(isPrivate: Bool = false, profileID: UUID? = nil) -> TotusMediaTask {
        TotusMediaTask(created: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .hls,
                       source: Self.site.appendingPathComponent("index.m3u8"),
                       option: TotusMediaOption(width: nil, height: nil, bandwidth: 0, hasSeparateAudio: false),
                       page: nil,
                       name: "Show",
                       profileID: profileID,
                       isPrivate: isPrivate,
                       customUserAgent: nil)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("The downloads did not get there in time")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Holds every fetch until it is opened.
private actor TotusFetchGate {
    private(set) var isOpen = false

    func open() {
        isOpen = true
    }
}

private struct TotusGatedFetcher: TotusSegmentFetching {
    let files: [URL: Data]
    let gate: TotusFetchGate

    func data(for resource: TotusMediaResource) async throws -> Data {
        while await !gate.isOpen {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let data = files[resource.url] else { throw URLError(.fileDoesNotExist) }
        return data
    }
}
