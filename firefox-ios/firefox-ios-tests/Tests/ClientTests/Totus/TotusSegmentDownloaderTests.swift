// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import XCTest

@testable import Client

final class TotusSegmentDownloaderTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TotusSegments-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    func testRun_downloadsEverySegmentAndAssemblesThemAfterTheirInitialization() async throws {
        let initA = resource("initA")
        let initB = resource("initB")
        let playlist = TotusMediaPlaylist(segments: [
            segment("s0", sequence: 0, initialization: initA),
            segment("s1", sequence: 1, initialization: initA),
            segment("s2", sequence: 2, initialization: initB),
        ], isComplete: true)
        let fetcher = FakeFetcher(responses: ["initA": "IA", "initB": "IB", "s0": "0", "s1": "1", "s2": "2"])
        let log = ProgressLog()
        let downloader = makeDownloader(playlist, fetcher: fetcher)

        try await downloader.run { log.append($0) }
        let output = folder.appendingPathComponent("out.mp4")
        try await downloader.assemble(into: output)

        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "IA01IB2")
        XCTAssertEqual(log.values.first, TotusSegmentDownloader.Progress(completed: 0, total: 3))
        XCTAssertEqual(log.values.last, TotusSegmentDownloader.Progress(completed: 3, total: 3))
        let initializations = await downloader.initializations
        XCTAssertEqual(initializations, [initA, initB])
    }

    func testRun_skipsSegmentsAlreadyOnDisk() async throws {
        let playlist = TotusMediaPlaylist(segments: [segment("s0"), segment("s1"), segment("s2")], isComplete: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: folder.appendingPathComponent(TotusSegmentDownloader.segmentFileName(1)))
        let fetcher = FakeFetcher(responses: ["s0": "0", "s2": "2"])
        let log = ProgressLog()

        let downloader = makeDownloader(playlist, fetcher: fetcher)
        try await downloader.run { log.append($0) }
        try await downloader.assemble(into: folder.appendingPathComponent("out.ts"))

        let requested = await fetcher.requests
        XCTAssertEqual(Set(requested), [url("s0"), url("s2")])
        XCTAssertEqual(log.values.first, TotusSegmentDownloader.Progress(completed: 1, total: 3))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("out.ts"), encoding: .utf8), "012")
    }

    func testRun_retriesAFailingSegment() async throws {
        let playlist = TotusMediaPlaylist(segments: [segment("s0")], isComplete: true)
        let fetcher = FakeFetcher(responses: ["s0": "0"], failures: ["s0": 2])

        try await makeDownloader(playlist, fetcher: fetcher, attempts: 3).run()

        let requested = await fetcher.requests
        XCTAssertEqual(requested, [url("s0"), url("s0"), url("s0")])
    }

    func testRun_givesUpAfterTheLastAttempt() async throws {
        let playlist = TotusMediaPlaylist(segments: [segment("s0"), segment("s1")], isComplete: true)
        let fetcher = FakeFetcher(responses: ["s0": "0", "s1": "1"], failures: ["s1": 5])

        do {
            try await makeDownloader(playlist, fetcher: fetcher, attempts: 2).run()
            XCTFail("The download should fail")
        } catch {
            guard case .failed(let segment, let attempts, _) = error as? TotusSegmentDownloader.Error else {
                return XCTFail("Unexpected error \(error)")
            }
            XCTAssertEqual(segment, 1)
            XCTAssertEqual(attempts, 2)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(TotusSegmentDownloader.segmentFileName(1)).path
        ))
    }

    func testRun_keepsToTheConcurrencyLimit() async throws {
        let names = (0..<12).map { "s\($0)" }
        let playlist = TotusMediaPlaylist(segments: names.map { segment($0) }, isComplete: true)
        let fetcher = FakeFetcher(responses: Dictionary(uniqueKeysWithValues: names.map { ($0, $0) }))

        try await makeDownloader(playlist, fetcher: fetcher, concurrency: 3).run()

        let most = await fetcher.mostInFlight
        XCTAssertLessThanOrEqual(most, 3)
        XCTAssertGreaterThanOrEqual(most, 1)
    }

    func testRun_decryptsAES128SegmentsAndFetchesEachKeyOnce() async throws {
        let plaintext = "Totus HLS segment, 33 bytes long!"
        let key = TotusSegmentKey(url: url("key"), iv: nil)
        let explicitIV = TotusSegmentKey(url: url("key"), iv: hex("0f0e0d0c0b0a09080706050403020100"))
        let playlist = TotusMediaPlaylist(segments: [
            segment("s7", sequence: 7, key: key),
            segment("s8", sequence: 8, key: explicitIV),
        ], isComplete: true)
        let fetcher = FakeFetcher(data: [
            url("key"): hex("000102030405060708090a0b0c0d0e0f"),
            url("s7"): hex("c1d8d965111569f7484513e98e4b88fadf16f4e1f8a9fe6f39d4102b2aa17090"
                + "ca0dac02afb0a9508f8492b1d9f180b9"),
            url("s8"): hex("103da3ac29912de5c148c2c4278c650789eccda8b6cf226d0a8bd405f2617067"
                + "9f0cee33c65862eba0d2009f414bfcc2"),
        ])

        let downloader = makeDownloader(playlist, fetcher: fetcher, concurrency: 2)
        try await downloader.run()
        try await downloader.assemble(into: folder.appendingPathComponent("out.ts"))

        let output = try String(contentsOf: folder.appendingPathComponent("out.ts"), encoding: .utf8)
        XCTAssertEqual(output, plaintext + plaintext)
        let requested = await fetcher.requests
        XCTAssertEqual(requested.filter { $0 == url("key") }.count, 1, "Both segments ask for the key at the same time")
    }

    func testRun_afterAKeyFetchFailed_fetchesTheKeyAgain() async throws {
        let playlist = TotusMediaPlaylist(segments: [
            segment("s7", sequence: 7, key: TotusSegmentKey(url: url("key"), iv: nil)),
        ], isComplete: true)
        let fetcher = FakeFetcher(data: [
            url("key"): hex("000102030405060708090a0b0c0d0e0f"),
            url("s7"): hex("c1d8d965111569f7484513e98e4b88fadf16f4e1f8a9fe6f39d4102b2aa17090"
                + "ca0dac02afb0a9508f8492b1d9f180b9"),
        ], failures: [url("key"): 2])
        let downloader = makeDownloader(playlist, fetcher: fetcher, attempts: 2)

        do {
            try await downloader.run()
            XCTFail("The first run should fail")
        } catch {
            XCTAssertNotNil(error as? TotusSegmentDownloader.Error, "Unexpected error \(error)")
        }
        try await downloader.run()

        let file = folder.appendingPathComponent(TotusSegmentDownloader.segmentFileName(0))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Totus HLS segment, 33 bytes long!")
    }

    func testRun_aParsedPlaylistWithAnEncryptedMap_decryptsTheMapAndTheSegment() async throws {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA-SEQUENCE:7
        #EXT-X-KEY:METHOD=AES-128,URI="key",IV=0x0f0e0d0c0b0a09080706050403020100
        #EXT-X-MAP:URI="init"
        #EXT-X-KEY:METHOD=AES-128,URI="key"
        #EXTINF:4,
        s7
        #EXT-X-ENDLIST
        """
        guard case let .media(playlist) = try TotusHLSPlaylistParser.parse(text, baseURL: url("index.m3u8")) else {
            return XCTFail("Not a media playlist")
        }
        let fetcher = FakeFetcher(data: [
            url("key"): hex("000102030405060708090a0b0c0d0e0f"),
            url("init"): hex("103da3ac29912de5c148c2c4278c650789eccda8b6cf226d0a8bd405f2617067"
                + "9f0cee33c65862eba0d2009f414bfcc2"),
            url("s7"): hex("c1d8d965111569f7484513e98e4b88fadf16f4e1f8a9fe6f39d4102b2aa17090"
                + "ca0dac02afb0a9508f8492b1d9f180b9"),
        ])
        let downloader = makeDownloader(playlist, fetcher: fetcher)
        let output = folder.appendingPathComponent("out.mp4")

        try await downloader.run()
        try await downloader.assemble(into: output)

        let plaintext = "Totus HLS segment, 33 bytes long!"
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), plaintext + plaintext)
        let requested = await fetcher.requests
        XCTAssertEqual(requested.filter { $0 == url("key") }.count, 1)
    }

    func testRun_anInitializationSectionWithCommonEncryption_isProtectedAndNotKept() async throws {
        let initialization = resource("init")
        let playlist = TotusMediaPlaylist(segments: [segment("s0", initialization: initialization)], isComplete: true)
        let fetcher = FakeFetcher(data: [url("init"): TotusTestBoxes.moov(sampleEntry: "encv"), url("s0"): Data("0".utf8)])
        let downloader = makeDownloader(playlist, fetcher: fetcher)

        do {
            try await downloader.run()
            XCTFail("An encrypted initialization section stops the download")
        } catch {
            XCTAssertEqual(error as? TotusMediaError, .protectedContent("mp4 encv"))
        }
        let initializationFile = folder.appendingPathComponent(TotusSegmentDownloader.initializationFileName(0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: initializationFile.path))
        let requested = await fetcher.requests
        XCTAssertEqual(requested, [url("init")])
    }

    func testRun_aFragmentWithSampleEncryption_isProtected() async throws {
        let fragment = TotusTestBoxes.box("moof", children: [
            TotusTestBoxes.box("traf", children: [TotusTestBoxes.box("senc", payload: Data(count: 8))]),
        ])
        let playlist = TotusMediaPlaylist(segments: [segment("s0")], isComplete: true)
        let downloader = makeDownloader(playlist, fetcher: FakeFetcher(data: [url("s0"): fragment]))

        do {
            try await downloader.run()
            XCTFail("A fragment with sample encryption stops the download")
        } catch {
            XCTAssertEqual(error as? TotusMediaError, .protectedContent("mp4 senc"))
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent(TotusSegmentDownloader.segmentFileName(0)).path
        ))
    }

    func testRun_whenCancelled_stopsWithACancellationError() async throws {
        let names = (0..<20).map { "s\($0)" }
        let playlist = TotusMediaPlaylist(segments: names.map { segment($0) }, isComplete: true)
        let fetcher = FakeFetcher(responses: Dictionary(uniqueKeysWithValues: names.map { ($0, $0) }))
        let downloader = makeDownloader(playlist, fetcher: fetcher, concurrency: 2)

        let task = Task { try await downloader.run() }
        task.cancel()

        do {
            try await task.value
            XCTFail("A cancelled download should not finish")
        } catch {
            XCTAssertTrue(error is CancellationError, "Unexpected error \(error)")
        }
        let requested = await fetcher.requests
        XCTAssertLessThan(requested.count, names.count)
    }

    func testRun_refusesAKeyThatIsNot16Bytes() async {
        let playlist = TotusMediaPlaylist(segments: [segment("s0", key: TotusSegmentKey(url: url("key"), iv: nil))],
                                          isComplete: true)
        let fetcher = FakeFetcher(data: [url("key"): Data([1, 2, 3]), url("s0"): Data(count: 16)])

        do {
            try await makeDownloader(playlist, fetcher: fetcher).run()
            XCTFail("The download should fail")
        } catch {
            XCTAssertEqual(error as? TotusSegmentDownloader.Error, .unusableKey(url("key")))
        }
    }

    func testRun_decryptsAnEncryptedInitializationSectionWithItsKey() async throws {
        let plaintext = "Totus HLS segment, 33 bytes long!"
        let initialization = resource("init")
        let initializationKey = TotusSegmentKey(url: url("key"), iv: hex("0f0e0d0c0b0a09080706050403020100"))
        let playlist = TotusMediaPlaylist(segments: [
            TotusMediaSegment(
                resource: resource("s0"),
                duration: 4,
                sequence: 0,
                initialization: initialization,
                initializationKey: initializationKey
            ),
        ], isComplete: true)
        let fetcher = FakeFetcher(data: [
            url("key"): hex("000102030405060708090a0b0c0d0e0f"),
            url("init"): hex("103da3ac29912de5c148c2c4278c650789eccda8b6cf226d0a8bd405f2617067"
                + "9f0cee33c65862eba0d2009f414bfcc2"),
            url("s0"): Data("|clear".utf8),
        ])

        let downloader = makeDownloader(playlist, fetcher: fetcher)
        try await downloader.run()
        try await downloader.assemble(into: folder.appendingPathComponent("out.mp4"))

        let output = try String(contentsOf: folder.appendingPathComponent("out.mp4"), encoding: .utf8)
        XCTAssertEqual(output, plaintext + "|clear")
    }

    func testBody_cutsTheRangeFromAWholeFileButKeepsA206Body() throws {
        let whole = Data("0123456789".utf8)
        let range = TotusByteRange(offset: 2, length: 3)

        XCTAssertEqual(try TotusTabSegmentFetcher.body(whole, status: 200, range: range), Data("234".utf8))
        XCTAssertEqual(try TotusTabSegmentFetcher.body(Data("234".utf8), status: 206, range: range), Data("234".utf8))
        XCTAssertEqual(try TotusTabSegmentFetcher.body(whole, status: 200, range: nil), whole)
        XCTAssertEqual(try TotusTabSegmentFetcher.body(whole.dropFirst(5), status: 200, range: range), Data("789".utf8))
        XCTAssertThrowsError(try TotusTabSegmentFetcher.body(Data("01".utf8), status: 200, range: range)) { error in
            XCTAssertEqual(error as? TotusTabSegmentFetcher.Error, .shortRange)
        }
        XCTAssertThrowsError(try TotusTabSegmentFetcher.body(Data("23".utf8), status: 206, range: range)) { error in
            XCTAssertEqual(error as? TotusTabSegmentFetcher.Error, .shortRange, "A 206 must be exactly the range")
        }
        XCTAssertThrowsError(try TotusTabSegmentFetcher.body(whole, status: 403, range: nil)) { error in
            XCTAssertEqual(error as? TotusTabSegmentFetcher.Error, .status(403))
        }
    }

    // MARK: - Helpers

    private func makeDownloader(
        _ playlist: TotusMediaPlaylist,
        fetcher: FakeFetcher,
        concurrency: Int = 4,
        attempts: Int = 3
    ) -> TotusSegmentDownloader {
        TotusSegmentDownloader(
            playlist: playlist,
            folder: folder,
            fetcher: fetcher,
            concurrency: concurrency,
            attempts: attempts,
            backoff: { _ in }
        )
    }

    private func url(_ name: String) -> URL {
        URL(string: "https://media.example/\(name)") ?? URL(fileURLWithPath: "/")
    }

    private func resource(_ name: String) -> TotusMediaResource {
        TotusMediaResource(url: url(name))
    }

    private func segment(
        _ name: String,
        sequence: Int = 0,
        initialization: TotusMediaResource? = nil,
        key: TotusSegmentKey? = nil
    ) -> TotusMediaSegment {
        TotusMediaSegment(
            resource: resource(name),
            duration: 4,
            sequence: sequence,
            initialization: initialization,
            key: key
        )
    }

    private func hex(_ text: String) -> Data {
        var data = Data()
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            data.append(UInt8(text[index..<next], radix: 16) ?? 0)
            index = next
        }
        return data
    }
}

private actor FakeFetcher: TotusSegmentFetching {
    private let responses: [URL: Data]
    private var failuresLeft: [URL: Int]
    private var inFlight = 0
    private(set) var requests: [URL] = []
    private(set) var mostInFlight = 0

    init(data: [URL: Data], failures: [URL: Int] = [:]) {
        responses = data
        failuresLeft = failures
    }

    init(responses: [String: String], failures: [String: Int] = [:]) {
        func url(_ name: String) -> URL { URL(string: "https://media.example/\(name)") ?? URL(fileURLWithPath: "/") }
        self.init(
            data: Dictionary(uniqueKeysWithValues: responses.map { (url($0.key), Data($0.value.utf8)) }),
            failures: Dictionary(uniqueKeysWithValues: failures.map { (url($0.key), $0.value) })
        )
    }

    func data(for resource: TotusMediaResource) async throws -> Data {
        requests.append(resource.url)
        inFlight += 1
        mostInFlight = max(mostInFlight, inFlight)
        defer { inFlight -= 1 }
        do {
            try await Task.sleep(nanoseconds: 5_000_000)
        } catch {
            // As URLSession does when its task is cancelled.
            throw URLError(.cancelled)
        }
        if let left = failuresLeft[resource.url], left > 0 {
            failuresLeft[resource.url] = left - 1
            throw URLError(.timedOut)
        }
        guard let data = responses[resource.url] else { throw URLError(.fileDoesNotExist) }
        return data
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [TotusSegmentDownloader.Progress] = []

    var values: [TotusSegmentDownloader.Progress] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func append(_ progress: TotusSegmentDownloader.Progress) {
        lock.lock()
        stored.append(progress)
        lock.unlock()
    }
}
