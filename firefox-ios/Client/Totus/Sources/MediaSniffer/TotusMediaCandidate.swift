// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

enum TotusMediaKind: String, Hashable, Sendable {
    /// An HLS playlist (`.m3u8`).
    case hls
    /// A DASH manifest (`.mpd`).
    case dash
    /// A whole video or audio file.
    case file
}

/// A video or audio a page plays, as the media scripts found it.
struct TotusMediaCandidate: Hashable, Sendable {
    let url: URL
    let kind: TotusMediaKind
    /// The MIME type the response or the page gave, when there was one.
    let mimeType: String?
    let isFromMainFrame: Bool

    /// This candidate with what `other`, found at the same URL, adds: a MIME type, which decides the kind, and the
    /// main frame.
    func merged(with other: TotusMediaCandidate) -> TotusMediaCandidate {
        let hasNewType = other.mimeType != nil
        return TotusMediaCandidate(url: url,
                                   kind: hasNewType ? other.kind : kind,
                                   mimeType: hasNewType ? other.mimeType : mimeType,
                                   isFromMainFrame: isFromMainFrame || other.isFromMainFrame)
    }
}

/// Decides what a media URL is: by its MIME type first, then by the extension of its path. Segments of a stream
/// (`.ts`, `.m4s`, `.aac`, `.vtt`, ...) and everything else are nothing, and so is any URL that is not http or https.
enum TotusMediaClassifier {
    private static let kindsByMIMEType: [String: TotusMediaKind] = [
        "application/vnd.apple.mpegurl": .hls,
        "application/x-mpegurl": .hls,
        "audio/mpegurl": .hls,
        "audio/x-mpegurl": .hls,
        "application/dash+xml": .dash,
        "video/mp4": .file,
        "video/quicktime": .file,
        "video/webm": .file,
        "video/x-m4v": .file,
        "audio/mp4": .file,
        "audio/mpeg": .file,
    ]

    private static let kindsByExtension: [String: TotusMediaKind] = [
        "m3u8": .hls,
        "mpd": .dash,
        "mp4": .file,
        "m4v": .file,
        "mov": .file,
        "webm": .file,
    ]

    /// A segment stays one whatever its MIME type: fMP4 segments are served as `video/mp4`.
    private static let segmentExtensions: Set<String> = [
        "ts", "m4s", "m4f", "aac", "ac3", "ec3", "vtt", "webvtt", "cmfv", "cmfa", "cmft",
    ]

    private static let segmentMIMETypes: Set<String> = [
        "video/mp2t", "video/iso.segment", "audio/aac", "audio/x-aac", "text/vtt",
    ]

    static func kind(url: URL, mimeType: String?) -> TotusMediaKind? {
        guard TotusMediaURL.isFetchable(url) else { return nil }
        let pathExtension = url.pathExtension.lowercased()
        let type = mimeType.map { essence(of: $0) } ?? ""
        guard !segmentExtensions.contains(pathExtension), !segmentMIMETypes.contains(type) else { return nil }
        return kindsByMIMEType[type] ?? kindsByExtension[pathExtension]
    }

    /// The kind the MIME type alone gives; nil for any other type, a segment's included.
    static func kind(mimeType: String) -> TotusMediaKind? {
        kindsByMIMEType[essence(of: mimeType)]
    }

    /// The MIME type without its parameters, in lowercase: `Video/MP4; codecs="avc1"` is `video/mp4`.
    static func essence(of mimeType: String) -> String {
        let type = mimeType.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return type.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
