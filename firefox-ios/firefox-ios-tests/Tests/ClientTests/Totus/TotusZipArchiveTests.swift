// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Compression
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
        let data = ZipBuilder(files: [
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
        var builder = ZipBuilder(files: [.init(path: "manifest.json", contents: Data("{}".utf8))])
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
        var data = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8))]).build()
        data.append(Data("trailing".utf8))

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .notAnArchive)
        }
    }

    func testATruncatedDirectory_isDamaged() throws {
        var builder = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8))])
        builder.entryCount = 2

        XCTAssertThrowsError(try TotusZipArchive(data: builder.build())) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedDirectory)
        }
    }

    func testPathsOutsideTheArchive_areRefused() {
        let paths = ["../evil.js", "/etc/passwd", "a/../../evil.js", "./a.js", "a//b.js", "a\\b.js", "a\u{0}.js", ""]
        for path in paths {
            let data = ZipBuilder(files: [.init(path: path, contents: Data("x".utf8))]).build()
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
        let link = ZipBuilder.File(path: "link", contents: Data("/etc".utf8), externalAttributes: 0o120777 << 16)
        let data = ZipBuilder(files: [link]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .symbolicLink("link"))
        }
    }

    func testTwoEntriesWithTheSamePathInAnyCase_areRefused() {
        let data = ZipBuilder(files: [
            .init(path: "Background.js", contents: Data("a".utf8)),
            .init(path: "background.js", contents: Data("b".utf8))
        ]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .duplicatePath("background.js"))
        }
    }

    func testAnEntryUnderAFile_isRefused() {
        let data = ZipBuilder(files: [
            .init(path: "lib", contents: Data("a".utf8)),
            .init(path: "lib/b.js", contents: Data("b".utf8))
        ]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: data)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .invalidPath("lib/b.js"))
        }
    }

    func testEncryptionAndOtherMethods_areRefused() {
        let encrypted = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8), flags: 1)]).build()
        let bzip2 = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8), method: 12)]).build()

        XCTAssertThrowsError(try TotusZipArchive(data: encrypted)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedFeature("encryption"))
        }
        XCTAssertThrowsError(try TotusZipArchive(data: bzip2)) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedMethod(path: "a.js", method: 12))
        }
    }

    func testZip64_isRefused() {
        var builder = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8))])
        builder.entryCount = 0xFFFF

        XCTAssertThrowsError(try TotusZipArchive(data: builder.build())) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .unsupportedFeature("ZIP64"))
        }
    }

    func testMoreThanTheLimits_isTooLarge() {
        let data = ZipBuilder(files: [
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
        let data = ZipBuilder(files: [.init(path: "a.js", contents: Data("a".utf8), crc: 1)]).build()
        let archive = try TotusZipArchive(data: data)

        XCTAssertThrowsError(try archive.file(at: "a.js")) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedEntry("a.js"))
        }
    }

    func testDeflateThatInflatesToMoreThanItsSize_isADamagedEntry() throws {
        let text = Data(repeating: 0x61, count: 10_000)
        let bomb = ZipBuilder.File(path: "bomb.js",
                                   contents: text,
                                   method: TotusZipArchive.Method.deflate,
                                   declaredSize: 100)
        let archive = try TotusZipArchive(data: ZipBuilder(files: [bomb]).build())

        XCTAssertThrowsError(try archive.file(at: "bomb.js")) {
            XCTAssertEqual($0 as? TotusZipArchive.Error, .damagedEntry("bomb.js"))
        }
    }

    func testALocalHeaderWithAnotherName_isADamagedEntry() throws {
        let file = ZipBuilder.File(path: "a.js", contents: Data("a".utf8), localPath: "b.js")
        let archive = try TotusZipArchive(data: ZipBuilder(files: [file]).build())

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
        let zip = ZipBuilder(files: [.init(path: "manifest.json", contents: Data("{}".utf8))]).build()
        var crx = Data("Cr24".utf8)
        crx.append(contentsOf: [3, 0, 0, 0, 4, 0, 0, 0, 1, 2, 3, 4])
        crx.append(zip)

        let archive = try TotusZipArchive(data: try TotusExtensionPackage.zipArchive(from: crx))

        XCTAssertEqual(try archive.file(at: "manifest.json"), Data("{}".utf8))
    }
}

/// Writes ZIP archives, including damaged ones.
private struct ZipBuilder {
    struct File {
        var path: String
        var contents: Data
        var method: UInt16 = TotusZipArchive.Method.stored
        var flags: UInt16 = 0
        var externalAttributes: UInt32 = 0o100644 << 16
        var crc: UInt32?
        var declaredSize: Int?
        var localPath: String?
    }

    var files: [File]
    var prefix = Data()
    var comment = Data()
    var entryCount: UInt16?

    func build() -> Data {
        var local = Data()
        var central = Data()
        for file in files {
            let stored = file.method == TotusZipArchive.Method.deflate ? Self.deflate(file.contents) : file.contents
            let crc = file.crc ?? TotusCRC32.checksum(file.contents)
            let size = UInt32(file.declaredSize ?? file.contents.count)
            let offset = UInt32(local.count)
            let name = Data(file.path.utf8)
            let localName = Data((file.localPath ?? file.path).utf8)

            local.appendAll(le32(0x04034B50), le16(20), le16(file.flags), le16(file.method), le16(0), le16(0))
            local.appendAll(le32(crc), le32(UInt32(stored.count)), le32(size))
            local.appendAll(le16(UInt16(localName.count)), le16(0), localName, stored)

            central.appendAll(le32(0x02014B50), le16(0x031E), le16(20), le16(file.flags), le16(file.method))
            central.appendAll(le16(0), le16(0), le32(crc), le32(UInt32(stored.count)), le32(size))
            central.appendAll(le16(UInt16(name.count)), le16(0), le16(0), le16(0), le16(0))
            central.appendAll(le32(file.externalAttributes), le32(offset), name)
        }
        let count = entryCount ?? UInt16(files.count)
        var data = prefix
        data.appendAll(local, central)
        data.appendAll(le32(0x06054B50), le16(0), le16(0), le16(count), le16(count))
        data.appendAll(le32(UInt32(central.count)), le32(UInt32(local.count)), le16(UInt16(comment.count)), comment)
        return data
    }

    private static func deflate(_ data: Data) -> Data {
        let source = [UInt8](data)
        var destination = [UInt8](repeating: 0, count: source.count + 1024)
        let written = destination.withUnsafeMutableBufferPointer { output in
            source.withUnsafeBufferPointer { input in
                compression_encode_buffer(output.baseAddress!,
                                          output.count,
                                          input.baseAddress!,
                                          input.count,
                                          nil,
                                          COMPRESSION_ZLIB)
            }
        }
        return Data(destination.prefix(written))
    }

    private func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    private func le32(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) })
    }
}

private extension Data {
    mutating func appendAll(_ parts: Data...) {
        parts.forEach { append($0) }
    }
}
