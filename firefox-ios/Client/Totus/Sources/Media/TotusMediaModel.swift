// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// A part of a file, as in an HTTP `Range: bytes=offset-(offset + length - 1)` header.
struct TotusByteRange: Equatable, Hashable, Sendable {
    let offset: Int64
    let length: Int64

    var httpRangeHeaderValue: String {
        "bytes=\(offset)-\(offset + length - 1)"
    }
}

/// Only http and https URLs from a playlist or manifest are fetched: never a file of the app, or a scheme that hands
/// the request to something else.
enum TotusMediaURL {
    static func isFetchable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
    }
}

/// A file, or a part of one, that a download fetches.
struct TotusMediaResource: Equatable, Hashable, Sendable {
    let url: URL
    let byteRange: TotusByteRange?

    init(url: URL, byteRange: TotusByteRange? = nil) {
        self.url = url
        self.byteRange = byteRange
    }
}

/// The standard HLS AES-128 key of a segment: AES-128-CBC with PKCS7 padding over the whole segment.
struct TotusSegmentKey: Equatable, Hashable, Sendable {
    let url: URL
    /// The 16-byte IV from the playlist. Without one, the IV is the segment's media sequence number.
    let iv: Data?

    func initializationVector(forSequence sequence: Int) -> Data {
        if let iv { return iv }
        var value = UInt64(clamping: sequence).bigEndian
        return Data(count: 8) + withUnsafeBytes(of: &value) { Data($0) }
    }
}

/// One media segment, in playback order.
struct TotusMediaSegment: Equatable, Sendable {
    let resource: TotusMediaResource
    /// In seconds.
    let duration: Double
    /// The HLS media sequence number, or the DASH segment number.
    let sequence: Int
    /// The initialization section (HLS `EXT-X-MAP`, DASH `Initialization`) that goes before this segment.
    let initialization: TotusMediaResource?
    /// The key of an HLS `EXT-X-MAP` that follows an AES-128 `EXT-X-KEY`, always with its IV.
    let initializationKey: TotusSegmentKey?
    let key: TotusSegmentKey?
    /// The segment starts after an HLS `EXT-X-DISCONTINUITY`.
    let isDiscontinuity: Bool

    init(
        resource: TotusMediaResource,
        duration: Double,
        sequence: Int,
        initialization: TotusMediaResource? = nil,
        initializationKey: TotusSegmentKey? = nil,
        key: TotusSegmentKey? = nil,
        isDiscontinuity: Bool = false
    ) {
        self.resource = resource
        self.duration = duration
        self.sequence = sequence
        self.initialization = initialization
        self.initializationKey = initializationKey
        self.key = key
        self.isDiscontinuity = isDiscontinuity
    }
}

/// The segments of one rendition, ready to download.
struct TotusMediaPlaylist: Equatable, Sendable {
    let segments: [TotusMediaSegment]
    /// False for a live stream whose list can still grow (no HLS `EXT-X-ENDLIST`, or a dynamic DASH manifest).
    let isComplete: Bool

    var duration: Double {
        segments.reduce(0) { $0 + $1.duration }
    }
}

/// Why a playlist or manifest cannot be downloaded.
enum TotusMediaError: Error, Equatable, Sendable {
    /// The text is not an HLS playlist or a DASH manifest.
    case notAPlaylist
    case malformed(String)
    /// DRM or any encryption other than standard HLS AES-128. Totus never downloads it.
    case protectedContent(String)
    case unsupported(String)
}
