// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// One `EXT-X-STREAM-INF` stream of an HLS master playlist.
struct TotusHLSVariant: Equatable, Sendable {
    let url: URL
    /// The peak bit rate, in bits per second.
    let bandwidth: Int
    let averageBandwidth: Int?
    let width: Int?
    let height: Int?
    let codecs: String?
    let frameRate: Double?
    let audioGroupID: String?
    let subtitlesGroupID: String?
}

/// One `EXT-X-MEDIA` rendition of an HLS master playlist.
struct TotusHLSRendition: Equatable, Sendable {
    enum Kind: String, Sendable {
        case audio = "AUDIO"
        case video = "VIDEO"
        case subtitles = "SUBTITLES"
        case closedCaptions = "CLOSED-CAPTIONS"
    }

    let kind: Kind
    let groupID: String
    let name: String
    let language: String?
    let isDefault: Bool
    /// Nil when the rendition is part of the variant streams.
    let url: URL?
}

// swiftlint:disable:next inclusive_language
struct TotusHLSMasterPlaylist: Equatable, Sendable {
    let variants: [TotusHLSVariant]
    let renditions: [TotusHLSRendition]
}

enum TotusHLSPlaylist: Equatable, Sendable {
    // swiftlint:disable:next inclusive_language
    case master(TotusHLSMasterPlaylist)
    case media(TotusMediaPlaylist)
}

/// Parses HLS playlists (RFC 8216). DRM, and any encryption other than standard AES-128, throws
/// `TotusMediaError.protectedContent` instead of returning segments.
enum TotusHLSPlaylistParser {
    /// `data` must be UTF-8.
    static func parse(_ data: Data, baseURL: URL) throws -> TotusHLSPlaylist {
        guard let text = String(data: data, encoding: .utf8) else {
            throw TotusMediaError.notAPlaylist
        }
        return try parse(text, baseURL: baseURL)
    }

    static func parse(_ text: String, baseURL: URL) throws -> TotusHLSPlaylist {
        let lines = TotusHLSLine.lines(of: text)
        guard lines.first == "#EXTM3U" else {
            throw TotusMediaError.notAPlaylist
        }
        let body = lines.dropFirst().map { TotusHLSLine($0) }
        guard body.contains(where: { $0.isTag("#EXT-X-STREAM-INF") }) else {
            var builder = TotusHLSMediaPlaylistBuilder(baseURL: baseURL)
            for line in body {
                try builder.add(line)
            }
            return .media(try builder.build())
        }
        guard !body.contains(where: { $0.isTag("#EXTINF") }) else {
            throw TotusMediaError.malformed("A playlist with both EXT-X-STREAM-INF and EXTINF")
        }
        var builder = TotusHLSMultivariantPlaylistBuilder(baseURL: baseURL)
        for line in body {
            try builder.add(line)
        }
        return .master(try builder.build())
    }
}

private enum TotusHLSLine {
    case tag(name: String, value: String)
    case uri(String)
    case comment

    private static let lineBreaks: Set<Character> = ["\n", "\r", "\r\n"]

    init(_ line: String) {
        guard line.hasPrefix("#") else {
            self = .uri(line)
            return
        }
        guard line.hasPrefix("#EXT") else {
            self = .comment
            return
        }
        guard let colon = line.firstIndex(of: ":") else {
            self = .tag(name: line, value: "")
            return
        }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        self = .tag(name: String(line[..<colon]), value: value)
    }

    /// The trimmed, non-blank lines of `text`, without a leading byte order mark.
    static func lines(of text: String) -> [String] {
        var body = Substring(text)
        if body.first == "\u{FEFF}" {
            body = body.dropFirst()
        }
        return body
            .split(whereSeparator: { Self.lineBreaks.contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func isTag(_ tagName: String) -> Bool {
        guard case let .tag(name, _) = self else { return false }
        return name == tagName
    }
}

private struct TotusHLSMultivariantPlaylistBuilder {
    let baseURL: URL
    var variants: [TotusHLSVariant] = []
    var renditions: [TotusHLSRendition] = []
    /// The attributes of an `EXT-X-STREAM-INF` that waits for its URI line.
    var pendingStream: TotusHLSAttributes?

    mutating func add(_ line: TotusHLSLine) throws {
        switch line {
        case let .tag(name, value):
            try addTag(name, value: value)
        case let .uri(uri):
            guard let attributes = pendingStream else {
                throw TotusMediaError.malformed("A URI without EXT-X-STREAM-INF: \(uri)")
            }
            let variant = try makeVariant(attributes, uri: uri)
            variants.append(variant)
            pendingStream = nil
        case .comment:
            break
        }
    }

    func build() throws -> TotusHLSMasterPlaylist {
        guard pendingStream == nil else {
            throw TotusMediaError.malformed("EXT-X-STREAM-INF without a URI")
        }
        return TotusHLSMasterPlaylist(variants: variants, renditions: renditions)
    }

    private mutating func addTag(_ name: String, value: String) throws {
        switch name {
        case "#EXT-X-STREAM-INF":
            guard pendingStream == nil else {
                throw TotusMediaError.malformed("EXT-X-STREAM-INF without a URI")
            }
            pendingStream = try TotusHLSAttributes(parsing: value)
        case "#EXT-X-MEDIA":
            let rendition = try makeRendition(TotusHLSAttributes(parsing: value))
            renditions.append(rendition)
        case "#EXT-X-SESSION-KEY":
            _ = try TotusHLSKey.parse(TotusHLSAttributes(parsing: value), baseURL: baseURL)
        default:
            break
        }
    }

    private func makeVariant(_ attributes: TotusHLSAttributes, uri: String) throws -> TotusHLSVariant {
        guard let bandwidth = attributes.integer("BANDWIDTH") else {
            throw TotusMediaError.malformed("EXT-X-STREAM-INF without a valid BANDWIDTH")
        }
        let url = try TotusHLSURI.resolve(uri, baseURL: baseURL)
        let resolution = attributes.resolution("RESOLUTION")
        return TotusHLSVariant(
            url: url,
            bandwidth: bandwidth,
            averageBandwidth: attributes.integer("AVERAGE-BANDWIDTH"),
            width: resolution?.width,
            height: resolution?.height,
            codecs: attributes["CODECS"],
            frameRate: attributes.decimal("FRAME-RATE"),
            audioGroupID: attributes["AUDIO"],
            subtitlesGroupID: attributes["SUBTITLES"]
        )
    }

    private func makeRendition(_ attributes: TotusHLSAttributes) throws -> TotusHLSRendition {
        guard let kindName = attributes["TYPE"], let kind = TotusHLSRendition.Kind(rawValue: kindName) else {
            throw TotusMediaError.malformed("EXT-X-MEDIA without a valid TYPE")
        }
        guard let groupID = attributes["GROUP-ID"], let name = attributes["NAME"] else {
            throw TotusMediaError.malformed("EXT-X-MEDIA without a GROUP-ID or a NAME")
        }
        var url: URL?
        if let uri = attributes["URI"] {
            url = try TotusHLSURI.resolve(uri, baseURL: baseURL)
        }
        return TotusHLSRendition(
            kind: kind,
            groupID: groupID,
            name: name,
            language: attributes["LANGUAGE"],
            isDefault: attributes["DEFAULT"] == "YES",
            url: url
        )
    }
}

private struct TotusHLSMediaPlaylistBuilder {
    let baseURL: URL
    var mediaSequence = 0
    var segments: [TotusMediaSegment] = []
    var isComplete = false
    var initialization: TotusMediaResource?
    var initializationKey: TotusSegmentKey?
    var key: TotusSegmentKey?
    var pendingDuration: Double?
    var pendingByteRange: TotusHLSByteRangeSpec?
    var pendingDiscontinuity = false

    mutating func add(_ line: TotusHLSLine) throws {
        switch line {
        case let .tag(name, value):
            try addTag(name, value: value)
        case let .uri(uri):
            try addSegment(uri)
        case .comment:
            break
        }
    }

    func build() throws -> TotusMediaPlaylist {
        guard pendingDuration == nil else {
            throw TotusMediaError.malformed("EXTINF without a URI")
        }
        return TotusMediaPlaylist(segments: segments, isComplete: isComplete)
    }

    private mutating func addTag(_ name: String, value: String) throws {
        switch name {
        case "#EXTINF":
            guard pendingDuration == nil else {
                throw TotusMediaError.malformed("EXTINF without a URI")
            }
            pendingDuration = try Self.duration(value)
        case "#EXT-X-MEDIA-SEQUENCE":
            guard segments.isEmpty, let sequence = Int(value), sequence >= 0 else {
                throw TotusMediaError.malformed("Invalid EXT-X-MEDIA-SEQUENCE: \(value)")
            }
            mediaSequence = sequence
        case "#EXT-X-BYTERANGE":
            pendingByteRange = try TotusHLSByteRangeSpec(value)
        case "#EXT-X-MAP":
            initialization = try makeInitialization(TotusHLSAttributes(parsing: value))
            if let key, key.iv == nil {
                throw TotusMediaError.malformed("An encrypted EXT-X-MAP without an IV")
            }
            initializationKey = key
        case "#EXT-X-KEY":
            key = try TotusHLSKey.parse(TotusHLSAttributes(parsing: value), baseURL: baseURL)
        case "#EXT-X-SESSION-KEY":
            _ = try TotusHLSKey.parse(TotusHLSAttributes(parsing: value), baseURL: baseURL)
        case "#EXT-X-DISCONTINUITY":
            pendingDiscontinuity = true
        case "#EXT-X-ENDLIST":
            isComplete = true
        case "#EXT-X-I-FRAMES-ONLY":
            throw TotusMediaError.unsupported("An I-frame playlist")
        case "#EXT-X-PLAYLIST-TYPE":
            if value == "VOD" {
                isComplete = true
            }
        default:
            break
        }
    }

    private mutating func addSegment(_ uri: String) throws {
        guard let duration = pendingDuration else {
            throw TotusMediaError.malformed("A segment URI without EXTINF: \(uri)")
        }
        let url = try TotusHLSURI.resolve(uri, baseURL: baseURL)
        let byteRange = try resolvePendingByteRange(for: url)
        let (sequence, overflow) = mediaSequence.addingReportingOverflow(segments.count)
        guard !overflow else {
            throw TotusMediaError.malformed("EXT-X-MEDIA-SEQUENCE is too large")
        }
        let segment = TotusMediaSegment(
            resource: TotusMediaResource(url: url, byteRange: byteRange),
            duration: duration,
            sequence: sequence,
            initialization: initialization,
            initializationKey: initialization == nil ? nil : initializationKey,
            key: key,
            isDiscontinuity: pendingDiscontinuity
        )
        segments.append(segment)
        pendingDuration = nil
        pendingByteRange = nil
        pendingDiscontinuity = false
    }

    /// Without an explicit offset, the range starts where the previous segment's range of the same URL ends.
    private func resolvePendingByteRange(for url: URL) throws -> TotusByteRange? {
        guard let spec = pendingByteRange else { return nil }
        guard spec.offset == nil else {
            return try spec.range(defaultOffset: 0)
        }
        guard let previous = segments.last?.resource,
              previous.url == url,
              let previousRange = previous.byteRange
        else {
            throw TotusMediaError.malformed("EXT-X-BYTERANGE without an offset after no range of the same URI")
        }
        return try spec.range(defaultOffset: previousRange.offset + previousRange.length)
    }

    private func makeInitialization(_ attributes: TotusHLSAttributes) throws -> TotusMediaResource {
        guard let uri = attributes["URI"] else {
            throw TotusMediaError.malformed("EXT-X-MAP without a URI")
        }
        let url = try TotusHLSURI.resolve(uri, baseURL: baseURL)
        guard let byteRangeText = attributes["BYTERANGE"] else {
            return TotusMediaResource(url: url)
        }
        let byteRange = try TotusHLSByteRangeSpec(byteRangeText).range(defaultOffset: 0)
        return TotusMediaResource(url: url, byteRange: byteRange)
    }

    private static func duration(_ value: String) throws -> Double {
        let text = value.prefix(while: { $0 != "," }).trimmingCharacters(in: .whitespaces)
        guard let duration = Double(text), duration.isFinite, duration >= 0 else {
            throw TotusMediaError.malformed("Invalid EXTINF duration: \(value)")
        }
        return duration
    }
}

/// The `length[@offset]` of `EXT-X-BYTERANGE`, or of the `BYTERANGE` attribute of `EXT-X-MAP`.
private struct TotusHLSByteRangeSpec {
    let length: Int64
    let offset: Int64?

    init(_ text: String) throws {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == 1 || parts.count == 2, let length = Int64(parts[0]), length > 0 else {
            throw TotusMediaError.malformed("Invalid byte range: \(text)")
        }
        self.length = length
        if parts.count == 1 {
            offset = nil
        } else if let offset = Int64(parts[1]), offset >= 0 {
            self.offset = offset
        } else {
            throw TotusMediaError.malformed("Invalid byte range: \(text)")
        }
    }

    func range(defaultOffset: Int64) throws -> TotusByteRange {
        let start = offset ?? defaultOffset
        guard start >= 0, start <= Int64.max - length else {
            throw TotusMediaError.malformed("A byte range past the largest possible file")
        }
        return TotusByteRange(offset: start, length: length)
    }
}

private enum TotusHLSKey {
    /// The key that `EXT-X-KEY` or `EXT-X-SESSION-KEY` attributes describe, nil for `METHOD=NONE`. Throws
    /// `.protectedContent` for DRM and for any encryption other than standard AES-128.
    static func parse(_ attributes: TotusHLSAttributes, baseURL: URL) throws -> TotusSegmentKey? {
        guard let method = attributes["METHOD"] else {
            throw TotusMediaError.malformed("A key without a METHOD")
        }
        if let keyFormat = attributes["KEYFORMAT"], keyFormat != "identity" {
            throw TotusMediaError.protectedContent("KEYFORMAT \(keyFormat)")
        }
        if method == "NONE" {
            return nil
        }
        guard method == "AES-128" else {
            throw TotusMediaError.protectedContent("METHOD \(method)")
        }
        guard let uri = attributes["URI"] else {
            throw TotusMediaError.malformed("An AES-128 key without a URI")
        }
        if uri.lowercased().hasPrefix("skd:") {
            throw TotusMediaError.protectedContent("A FairPlay key URI")
        }
        let url = try TotusHLSURI.resolve(uri, baseURL: baseURL)
        guard let ivText = attributes["IV"] else {
            return TotusSegmentKey(url: url, iv: nil)
        }
        let iv = try initializationVector(ivText)
        return TotusSegmentKey(url: url, iv: iv)
    }

    /// `0x` or `0X` and 32 hexadecimal digits.
    private static func initializationVector(_ text: String) throws -> Data {
        let digits = Array(text.utf8.dropFirst(2))
        guard text.hasPrefix("0x") || text.hasPrefix("0X"), digits.count == 32 else {
            throw TotusMediaError.malformed("Invalid IV: \(text)")
        }
        var bytes = Data()
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else {
                throw TotusMediaError.malformed("Invalid IV: \(text)")
            }
            bytes.append((high << 4) | low)
        }
        return bytes
    }

    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return digit - UInt8(ascii: "A") + 10
        default:
            return nil
        }
    }
}

private enum TotusHLSURI {
    private static let allowedCharacters = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "%#"))

    static func resolve(_ uri: String, baseURL: URL) throws -> URL {
        guard !uri.isEmpty else {
            throw TotusMediaError.malformed("An empty URI")
        }
        let resolved = URL(string: uri, relativeTo: baseURL)?.absoluteURL
            ?? uri.addingPercentEncoding(withAllowedCharacters: allowedCharacters)
                .flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL }
        guard let url = resolved else {
            throw TotusMediaError.malformed("Invalid URI: \(uri)")
        }
        guard TotusMediaURL.isFetchable(url) else {
            throw TotusMediaError.unsupported("A URI that is not http or https: \(uri)")
        }
        return url
    }
}

/// The `NAME=VALUE` pairs of an HLS attribute list, quoted string values without their quotes.
private struct TotusHLSAttributes {
    private let values: [String: String]

    init(parsing text: String) throws {
        var values: [String: String] = [:]
        var scanner = TotusHLSAttributeScanner(text: Substring(text))
        while let name = try scanner.nextName() {
            guard values[name] == nil else {
                throw TotusMediaError.malformed("A repeated attribute: \(name)")
            }
            values[name] = try scanner.nextValue()
        }
        self.values = values
    }

    subscript(name: String) -> String? {
        values[name]
    }

    func integer(_ name: String) -> Int? {
        values[name].flatMap { Int($0) }
    }

    func decimal(_ name: String) -> Double? {
        guard let value = values[name].flatMap({ Double($0) }), value.isFinite else { return nil }
        return value
    }

    /// A `WIDTHxHEIGHT` value.
    func resolution(_ name: String) -> (width: Int, height: Int)? {
        let parts = values[name]?.split(whereSeparator: { $0 == "x" || $0 == "X" }) ?? []
        guard parts.count == 2,
              let width = Int(parts[0]),
              let height = Int(parts[1]),
              width > 0,
              height > 0
        else { return nil }
        return (width, height)
    }
}

private struct TotusHLSAttributeScanner {
    private static let nameCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    )
    private static let blanks: Set<Character> = [" ", "\t"]

    var text: Substring

    /// The next attribute name, or nil at the end of the list.
    mutating func nextName() throws -> String? {
        text = text.drop(while: { $0 == "," || Self.blanks.contains($0) })
        guard !text.isEmpty else { return nil }
        guard let equals = text.firstIndex(of: "=") else {
            throw TotusMediaError.malformed("An attribute without a value: \(text)")
        }
        let name = text[..<equals].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.unicodeScalars.allSatisfy({ Self.nameCharacters.contains($0) }) else {
            throw TotusMediaError.malformed("Invalid attribute name: \(name)")
        }
        text = text[text.index(after: equals)...]
        return name
    }

    /// The value of the attribute that `nextName()` just returned.
    mutating func nextValue() throws -> String {
        text = text.drop(while: { Self.blanks.contains($0) })
        guard text.first == "\"" else {
            let end = text.firstIndex(of: ",") ?? text.endIndex
            let value = text[..<end].trimmingCharacters(in: .whitespaces)
            text = text[end...]
            return value
        }
        let quoted = text.dropFirst()
        guard let closingQuote = quoted.firstIndex(of: "\"") else {
            throw TotusMediaError.malformed("An unterminated quoted string")
        }
        text = quoted[quoted.index(after: closingQuote)...].drop(while: { Self.blanks.contains($0) })
        guard text.isEmpty || text.first == "," else {
            throw TotusMediaError.malformed("Text after a quoted string: \(text)")
        }
        return String(quoted[..<closingQuote])
    }
}
