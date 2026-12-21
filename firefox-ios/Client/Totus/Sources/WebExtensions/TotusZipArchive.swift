// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Compression
import Foundation

/// A ZIP archive read from memory (D42). Only stored and Deflate entries; no ZIP64, encryption, multiple disks or
/// symbolic links. Every offset and size is checked against the archive, every path has to stay inside it, two
/// entries may not have the same path in any letter case, and the contents of an entry have to match its size and
/// CRC-32. Bytes before the archive, such as a CRX header, are allowed.
struct TotusZipArchive: Sendable {
    struct Limits: Equatable, Sendable {
        var maxEntries: Int
        var maxEntrySize: Int
        var maxTotalSize: Int

        static let extensionPackage = Limits(maxEntries: 20_000, maxEntrySize: 128 << 20, maxTotalSize: 512 << 20)
    }

    struct Entry: Equatable, Sendable {
        /// The path inside the archive, components separated by "/"; a directory's ends with "/".
        let path: String
        let method: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int

        var isDirectory: Bool {
            path.hasSuffix("/")
        }
    }

    enum Error: Swift.Error, Equatable, Sendable {
        case notAnArchive
        case damagedDirectory
        /// ZIP64, encryption or more than one disk.
        case unsupportedFeature(String)
        case unsupportedMethod(path: String, method: UInt16)
        /// Absolute, with `.` or `..`, with a backslash or a control character, not UTF-8, or under a file.
        case invalidPath(String)
        case symbolicLink(String)
        case duplicatePath(String)
        case tooLarge
        /// The entry's header, size or checksum does not match the directory.
        case damagedEntry(String)
        case destinationExists
    }

    enum Method {
        static let stored: UInt16 = 0
        static let deflate: UInt16 = 8
    }

    private enum Signature {
        static let localFile: UInt32 = 0x04034B50
        static let centralFile: UInt32 = 0x02014B50
        static let end: UInt32 = 0x06054B50
        static let zip64Locator: UInt32 = 0x07064B50
    }

    private enum Size {
        static let end = 22
        static let centralFile = 46
        static let localFile = 30
        static let zip64Locator = 20
        static let maxComment = 0xFFFF
        static let maxPath = 1024
    }

    let entries: [Entry]
    private let bytes: [UInt8]
    /// Where the archive starts in `bytes`: offsets in it count from there.
    private let base: Int
    private let centralDirectoryStart: Int

    init(data: Data, limits: Limits = .extensionPackage) throws {
        let bytes = [UInt8](data)
        let end = try Self.endRecord(in: bytes)
        let diskNumber = try Self.uint16(bytes, end + 4)
        let directoryDisk = try Self.uint16(bytes, end + 6)
        let entriesOnDisk = try Self.uint16(bytes, end + 8)
        let entryCount = try Self.uint16(bytes, end + 10)
        let directorySize = try Self.uint32(bytes, end + 12)
        let directoryOffset = try Self.uint32(bytes, end + 16)
        var hasZip64Locator = false
        if end >= Size.zip64Locator {
            hasZip64Locator = try Self.uint32(bytes, end - Size.zip64Locator) == Signature.zip64Locator
        }
        guard !hasZip64Locator, entryCount != 0xFFFF, directorySize != 0xFFFF_FFFF, directoryOffset != 0xFFFF_FFFF
        else { throw Error.unsupportedFeature("ZIP64") }
        guard diskNumber == 0, directoryDisk == 0, entriesOnDisk == entryCount else {
            throw Error.unsupportedFeature("multiple disks")
        }
        guard Int(entryCount) <= limits.maxEntries else { throw Error.tooLarge }

        let directoryStart = end - Int(directorySize)
        let base = directoryStart - Int(directoryOffset)
        guard directoryStart >= 0, base >= 0 else { throw Error.damagedDirectory }

        var entries: [Entry] = []
        var offset = directoryStart
        var totalSize = 0
        for _ in 0..<entryCount {
            let (entry, next) = try Self.centralEntry(in: bytes, at: offset, end: end)
            guard entry.size <= limits.maxEntrySize else { throw Error.tooLarge }
            totalSize += entry.size
            guard totalSize <= limits.maxTotalSize else { throw Error.tooLarge }
            entries.append(entry)
            offset = next
        }
        guard offset == end else { throw Error.damagedDirectory }
        try Self.checkPaths(of: entries)

        self.entries = entries
        self.bytes = bytes
        self.base = base
        self.centralDirectoryStart = directoryStart
    }

    func entry(at path: String) -> Entry? {
        entries.first { $0.path == path }
    }

    /// The contents of the file at `path`, or nil when the archive has no such file.
    func file(at path: String) throws -> Data? {
        guard let entry = entry(at: path), !entry.isDirectory else { return nil }
        return try contents(of: entry)
    }

    func contents(of entry: Entry) throws -> Data {
        let damaged = Error.damagedEntry(entry.path)
        let header = base + entry.localHeaderOffset
        guard header + Size.localFile <= centralDirectoryStart,
              try Self.uint32(bytes, header) == Signature.localFile,
              try Self.uint16(bytes, header + 8) == entry.method,
              try Self.uint16(bytes, header + 6) & Self.encryptionFlags == 0
        else { throw damaged }
        let nameStart = header + Size.localFile
        let nameEnd = try nameStart + Int(Self.uint16(bytes, header + 26))
        let dataStart = try nameEnd + Int(Self.uint16(bytes, header + 28))
        let dataEnd = dataStart + entry.compressedSize
        guard dataEnd <= centralDirectoryStart, bytes[nameStart..<nameEnd].elementsEqual(entry.path.utf8) else {
            throw damaged
        }
        let stored = bytes[dataStart..<dataEnd]
        let output: [UInt8]? = entry.method == Method.stored ? Array(stored) : Self.inflate(stored, size: entry.size)
        guard let output, output.count == entry.size, TotusCRC32.checksum(output) == entry.crc32 else { throw damaged }
        return Data(output)
    }

    /// Writes every entry under `directory`, which must not exist yet, with the protection the rest of Totus's files
    /// have.
    func extract(to directory: URL, fileManager: FileManager = .default) throws {
        guard !fileManager.fileExists(atPath: directory.path) else { throw Error.destinationExists }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = directory.standardizedFileURL.path + "/"
        for entry in entries {
            let destination = directory.appendingPathComponent(entry.path, isDirectory: entry.isDirectory)
                .standardizedFileURL
            guard destination.path.hasPrefix(root) else { throw Error.invalidPath(entry.path) }
            if entry.isDirectory {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            let options: Data.WritingOptions = [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication]
            try contents(of: entry).write(to: destination, options: options)
        }
    }

    // MARK: - Reading the directory

    /// Bit 0: encrypted; bit 6: strong encryption.
    private static let encryptionFlags: UInt16 = 0x41
    private static let unixHost: UInt16 = 3
    private static let fileTypeMask: UInt32 = 0o170000
    private static let symbolicLinkType: UInt32 = 0o120000

    /// The end of central directory record, whose comment has to reach the end of the data.
    private static func endRecord(in bytes: [UInt8]) throws -> Int {
        guard bytes.count >= Size.end else { throw Error.notAnArchive }
        let lowest = max(0, bytes.count - Size.end - Size.maxComment)
        var offset = bytes.count - Size.end
        while offset >= lowest {
            if try uint32(bytes, offset) == Signature.end,
               try offset + Size.end + Int(uint16(bytes, offset + 20)) == bytes.count {
                return offset
            }
            offset -= 1
        }
        throw Error.notAnArchive
    }

    private static func centralEntry(in bytes: [UInt8], at offset: Int, end: Int) throws -> (Entry, next: Int) {
        guard offset + Size.centralFile <= end, try uint32(bytes, offset) == Signature.centralFile else {
            throw Error.damagedDirectory
        }
        let madeBy = try uint16(bytes, offset + 4)
        let flags = try uint16(bytes, offset + 8)
        let method = try uint16(bytes, offset + 10)
        let crc32 = try uint32(bytes, offset + 16)
        let compressedSize = try uint32(bytes, offset + 20)
        let size = try uint32(bytes, offset + 24)
        let nameEnd = try offset + Size.centralFile + Int(uint16(bytes, offset + 28))
        let next = try nameEnd + Int(uint16(bytes, offset + 30)) + Int(uint16(bytes, offset + 32))
        let startDisk = try uint16(bytes, offset + 34)
        let attributes = try uint32(bytes, offset + 38)
        let localOffset = try uint32(bytes, offset + 42)
        guard next <= end else { throw Error.damagedDirectory }

        let nameBytes = bytes[(offset + Size.centralFile)..<nameEnd]
        guard let path = String(bytes: nameBytes, encoding: .utf8), isSafe(path) else {
            throw Error.invalidPath(String(decoding: nameBytes, as: UTF8.self))
        }
        guard flags & encryptionFlags == 0 else { throw Error.unsupportedFeature("encryption") }
        guard compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF, localOffset != 0xFFFF_FFFF, startDisk != 0xFFFF else {
            throw Error.unsupportedFeature("ZIP64")
        }
        guard startDisk == 0 else { throw Error.unsupportedFeature("multiple disks") }
        guard method == Method.stored || method == Method.deflate else {
            throw Error.unsupportedMethod(path: path, method: method)
        }
        guard madeBy >> 8 != unixHost || (attributes >> 16) & fileTypeMask != symbolicLinkType else {
            throw Error.symbolicLink(path)
        }
        let entry = Entry(path: path,
                          method: method,
                          crc32: crc32,
                          compressedSize: Int(compressedSize),
                          size: Int(size),
                          localHeaderOffset: Int(localOffset))
        let isConsistent = entry.isDirectory
            ? entry.size == 0
            : method != Method.stored || entry.compressedSize == entry.size
        guard isConsistent else { throw Error.damagedEntry(path) }
        return (entry, next)
    }

    /// A relative path of non-empty components other than `.` and `..`, without backslashes or control characters.
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty,
              path.utf8.count <= Size.maxPath,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { return false }
        var components = path.split(separator: "/", omittingEmptySubsequences: false)
        if path.hasSuffix("/") {
            components.removeLast()
        }
        return !components.isEmpty && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// No two entries share a path in any letter case, and no entry is under a file.
    private static func checkPaths(of entries: [Entry]) throws {
        var seen: Set<String> = []
        var files: Set<String> = []
        for entry in entries {
            let key = key(of: entry.path)
            guard seen.insert(key).inserted else { throw Error.duplicatePath(entry.path) }
            if !entry.isDirectory {
                files.insert(key)
            }
        }
        for entry in entries {
            var parent = key(of: entry.path)
            while let slash = parent.lastIndex(of: "/") {
                parent = String(parent[..<slash])
                guard !files.contains(parent) else { throw Error.invalidPath(entry.path) }
            }
        }
    }

    private static func key(of path: String) -> String {
        (path.hasSuffix("/") ? String(path.dropLast()) : path).lowercased()
    }

    // MARK: - Bytes

    /// Raw Deflate, as ZIP stores it, into at most `size` bytes; nil when it is damaged or longer.
    private static func inflate(_ input: ArraySlice<UInt8>, size: Int) -> [UInt8]? {
        guard !input.isEmpty else { return nil }
        var output = [UInt8](repeating: 0, count: size + 1)
        let written = input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination -> Int in
                guard let sourceAddress = source.baseAddress, let destinationAddress = destination.baseAddress else {
                    return -1
                }
                return compression_decode_buffer(destinationAddress,
                                                 destination.count,
                                                 sourceAddress,
                                                 source.count,
                                                 nil,
                                                 COMPRESSION_ZLIB)
            }
        }
        guard written == size else { return nil }
        output.removeLast()
        return output
    }

    private static func uint16(_ bytes: [UInt8], _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { throw Error.damagedDirectory }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func uint32(_ bytes: [UInt8], _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { throw Error.damagedDirectory }
        return (0..<4).reduce(UInt32(0)) { value, index in
            value | UInt32(bytes[offset + index]) << (8 * UInt32(index))
        }
    }
}

/// The CRC-32 ZIP uses (IEEE 802.3, reflected).
enum TotusCRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in
            value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
    }

    static func checksum<Bytes: Sequence>(_ bytes: Bytes) -> UInt32 where Bytes.Element == UInt8 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
