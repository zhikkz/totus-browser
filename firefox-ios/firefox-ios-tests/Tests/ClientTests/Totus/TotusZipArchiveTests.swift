// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusZipArchiveTests: XCTestCase {
    /// Written by Python's zipfile: a directory, a Deflate `manifest.json` and a stored `icons/readme.txt`.
    private static let pythonArchive = """
        UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAAGAAAAaWNvbnMvUEsDBBQAAAAIAG0GkF17LxeWPgAAABMBAAANAAAAbWFuaWZlc3QuanNvbqtW\
        yk3My0xLLS6JL0stKs7Mz1OyUjDWUVDKS8xNBTKVojILlIBchKSSoZ4BSCQltTi5KLOgBCqaOEyAUi0AUEsDBBQAAAAAAG0GkF2R7tOJDAAA\
        AAwAAAAQAAAAaWNvbnMvcmVhZG1lLnR4dHN0b3JlZCB0ZXh0ClBLAQIUAxQAAAAAAAAAIQAAAAAAAAAAAAAAAAAGAAAAAAAAAAAAAACAAQAA\
        AABpY29ucy9QSwECFAMUAAAACABtBpBdey8Xlj4AAAATAQAADQAAAAAAAAAAAAAAgAEkAAAAbWFuaWZlc3QuanNvblBLAQIUAxQAAAAAAG0G\
        kF2R7tOJDAAAAAwAAAAQAAAAAAAAAAAAAACAAY0AAABpY29ucy9yZWFkbWUudHh0UEsFBgAAAAADAAMArQAAAMcAAAAAAA==
        """

    private var temporaryDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("TotusZipArchiveTests-\(UUID().uuidString)")

    override func setUp() {
        super.setUp()
        try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: temporaryDirectory)
        super.tearDown()
    }

    func testCRC32_ofTheStandardCheckString() {
        XCTAssertEqual(TotusCRC32.checksum(Array("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(TotusCRC32.checksum([UInt8]()), 0)
    }

    func testAnArchiveWrittenByAnotherTool_readsEveryEntry() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.pythonArchive))

        let archive = try TotusZipArchive(data: data)

        XCTAssertEqual(archive.entries.map(\.path), ["icons/", "manifest.json", "icons/readme.txt"])
        XCTAssertEqual(archive.entry(at: "manifest.json")?.method, TotusZipArchive.Method.deflate)
        let manifest = try XCTUnwrap(archive.file(at: "manifest.json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        XCTAssertEqual(object["name"] as? String, "Zip")
        XCTAssertEqual(try archive.file(at: "icons/readme.txt"), Data("stored text\n".utf8))
        XCTAssertNil(try archive.file(at: "icons/"))
        XCTAssertNil(try archive.file(at: "missing.js"))
    }

    func testStoredAndDeflateEntries_readBackTheirContents() throws {
        let text = Data(String(repeating: "chrome.runtime.onInstalled; ", count: 50).utf8)
        let data = TotusTestZip(files: [
            .init(path: "background.js", contents: text, method: TotusZipArchive.Method.deflate),
            .init(path: "empty.txt", contents: Data()),
            .init(path: "_locales/en/messages.json", contents: Data("{}".utf8))
        ]).build()

        let archive = try TotusZipArchive(data: data)

        XCTAssertLessThan(try XCTUnwrap(archive.entry(at: "background.js")).compressedSize, text.count)
        XCTAssertEqual(try archive.file(at: "background.js"), text)
        XCTAssertEqual(try archive.file(at: "empty.txt"), Data())
        XCTAssertEqual(try archive.file(at: "_locales/en/messages.json"), Data("{}".utf8))
    }

    func testBytesBeforeTheArchiveAndAComment_areAllowed() throws {
        var builder = TotusTestZip(files: [.init(path: "manifest.json", contents: Data("{}".utf8))])
        builder.prefix = Data("Cr24 header bytes".utf8)
        builder.comment = Data("a comment".utf8)

        let archive = try TotusZipArchive(data: builder.build())

        XCTAssertEqual(try archive.file(at: "manifest.json"), Data("{}".utf8))
    }

    func testSomethingElse_isNotAnArchive() {
        XCTAssertThrowsError(try TotusZipArchive(data: Data("not a zip at all, just text".utf8))) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .notAnArchive)
        }
        XCTAssertThrowsError(try TotusZipArchive(data: Data([0x50, 0x4B]))) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .notAnArchive)
        }
    }

    func testBytesAfterTheEndRecord_areRefused() {
        var data = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8))]).build()
        data.append(Data("trailing".utf8))

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .notAnArchive)
        }
    }

    func testATruncatedDirectory_isDamaged() throws {
        var builder = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8))])
        builder.entryCount = 2

        XCTAssertThrowsError(try TotusZipArchive(data: builder.build())) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedDirectory)
        }
    }

    func testPathsOutsideTheArchive_areRefused() {
        let paths = ["../evil.js", "/etc/passwd", "a/../../evil.js", "./a.js", "a//b.js", "a\\b.js", "a\u{0}.js", ""]
        for path in paths {
            let data = TotusTestZip(files: [.init(path: path, contents: Data("x".utf8))]).build()
            XCTAssertThrowsError(try TotusZipArchive(data: data), path) {
                XCTAssertEqual($0 as? TotusZipArchive.Error, .invalidPath(path), path)
            }
        }
    }

    func testIsSafe_acceptsOrdinaryRelativePaths() {
        XCTAssertTrue(TotusZipArchive.isSafe("manifest.json"))
        XCTAssertTrue(TotusZipArchive.isSafe("_locales/zh_CN/messages.json"))
        XCTAssertTrue(TotusZipArchive.isSafe("icons/"))
        XCTAssertTrue(TotusZipArchive.isSafe("a..b/c.js"))
        XCTAssertFalse(TotusZipArchive.isSafe("/"))
        XCTAssertFalse(TotusZipArchive.isSafe(".."))
    }

    func testASymbolicLink_isRefused() {
        let link = TotusTestZip.File(path: "link", contents: Data("/etc".utf8), externalAttributes: 0o120777 << 16)
        let data = TotusTestZip(files: [link]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .symbolicLink("link"))
        }
    }

    func testTwoEntriesWithTheSamePathInAnyCase_areRefused() {
        let data = TotusTestZip(files: [
            .init(path: "Background.js", contents: Data("a".utf8)),
            .init(path: "background.js", contents: Data("b".utf8))
        ]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .duplicatePath("background.js"))
        }
    }

    func testAnEntryUnderAFile_isRefused() {
        let data = TotusTestZip(files: [
            .init(path: "lib", contents: Data("a".utf8)),
            .init(path: "lib/b.js", contents: Data("b".utf8))
        ]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .invalidPath("lib/b.js"))
        }
    }

    func testEncryptionAndOtherMethods_areRefused() {
        let encrypted = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8), flags: 1)]).build()
        let bzip2 = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8), method: 12)]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: encrypted)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedFeature("encryption"))
        }
        XCTAssertThrowsError(try TotusZipArchive(data: bzip2)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedMethod(path: "a.js", method: 12))
        }
    }

    func testZip64_isRefused() {
        var builder = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8))])
        builder.entryCount = 0xFFFF

        XCTAssertThrowsError(try TotusZipArchive(data: builder.build())) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedFeature("ZIP64"))
        }
    }

    func testMoreThanTheLimits_isTooLarge() {
        let data = TotusTestZip(files: [
            .init(path: "a.js", contents: Data(repeating: 0x61, count: 600)),
            .init(path: "b.js", contents: Data(repeating: 0x62, count: 600))
        ]).build()

        let entries = TotusZipArchive.Limits(maxEntries: 1, maxEntrySize: 1000, maxTotalSize: 2000)
        let entrySize = TotusZipArchive.Limits(maxEntries: 10, maxEntrySize: 500, maxTotalSize: 2000)
        let total = TotusZipArchive.Limits(maxEntries: 10, maxEntrySize: 1000, maxTotalSize: 1000)
        for limits in [entries, entrySize, total] {
            XCTAssertThrowsError(try TotusZipArchive(data: data, limits: limits)) {
                XCTAssertEqual($0 as? TotusZipArchive.Error, .tooLarge)
            }
        }
        XCTAssertNoThrow(try TotusZipArchive(data: data,
                                             limits: .init(maxEntries: 2, maxEntrySize: 600, maxTotalSize: 1200)))
    }

    func testAWrongChecksum_isADamagedEntry() throws {
        let data = TotusTestZip(files: [.init(path: "a.js", contents: Data("a".utf8), crc: 1)]).build()
        let archive = try TotusZipArchive(data: data)

        XCTAssertThrowsError(try archive.file(at: "a.js")) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedEntry("a.js"))
        }
    }

    func testDeflateThatInflatesToMoreThanItsSize_isADamagedEntry() throws {
        let text = Data(repeating: 0x61, count: 10_000)
        let bomb = TotusTestZip.File(path: "bomb.js",
                                     contents: text,
                                     method: TotusZipArchive.Method.deflate,
                                     declaredSize: 100)
        let archive = try TotusZipArchive(data: TotusTestZip(files: [bomb]).build())

        XCTAssertThrowsError(try archive.file(at: "bomb.js")) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedEntry("bomb.js"))
        }
    }

    func testALocalHeaderWithAnotherName_isADamagedEntry() throws {
        let file = TotusTestZip.File(path: "a.js", contents: Data("a".utf8), localPath: "b.js")
        let archive = try TotusZipArchive(data: TotusTestZip(files: [file]).build())

        XCTAssertThrowsError(try archive.file(at: "a.js")) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedEntry("a.js"))
        }
    }

    func testExtract_writesEveryFileUnderTheDirectory() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.pythonArchive))
        let archive = try TotusZipArchive(data: data)
        let destination = temporaryDirectory.appendingPathComponent("extension")

        try archive.extract(to: destination)

        let readme = try Data(contentsOf: destination.appendingPathComponent("icons/readme.txt"))
        XCTAssertEqual(readme, Data("stored text\n".utf8))
        let manifest = try Data(contentsOf: destination.appendingPathComponent("manifest.json"))
        XCTAssertEqual(manifest, try archive.file(at: "manifest.json"))
    }

    func testExtract_intoAnExistingDirectory_isRefused() throws {
        let archive = try TotusZipArchive(data: try XCTUnwrap(Data(base64Encoded: Self.pythonArchive)))

        XCTAssertThrowsError(try archive.extract(to: temporaryDirectory)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .destinationExists)
        }
    }

    func testThePackageOfACRX_isAnArchive() throws {
        let zip = TotusTestZip(files: [.init(path: "manifest.json", contents: Data("{}".utf8))]).build()
        var crx = Data("Cr24".utf8)
        crx.append(contentsOf: [3, 0, 0, 0, 4, 0, 0, 0, 1, 2, 3, 4])
        crx.append(zip)

        let archive = try TotusZipArchive(data: try TotusExtensionPackage.zipArchive(from: crx))

        XCTAssertEqual(try archive.file(at: "manifest.json"), Data("{}".utf8))
    }
}
