// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// What one download of a stream fetches: the video, with its audio when the two come together, and the audio when
/// it comes on its own.
struct TotusMediaSelection: Equatable, Sendable {
    let video: TotusMediaPlaylist
    let audio: TotusMediaPlaylist?
}

/// Finds again, in a playlist or manifest read when the download starts, the version the person picked in the video
/// list, by its size and bit rate.
enum TotusMediaSelector {
    typealias Read = @Sendable (URL) async throws -> Data

    static func hls(source: URL, option: TotusMediaOption, read: Read) async throws -> TotusMediaSelection {
        switch try TotusHLSPlaylistParser.parse(try await read(source), baseURL: source) {
        case .media(let playlist):
            return TotusMediaSelection(video: try complete(playlist), audio: nil)
        case .master(let variantSet):
            let ranked = variantSet.variants.sorted {
                TotusMediaInspector.isBetter(($0.width, $0.height),
                                             $0.bandwidth,
                                             than: ($1.width, $1.height),
                                             $1.bandwidth)
            }
            guard let variant = ranked.first(where: {
                matches(option, width: $0.width, height: $0.height, bandwidth: $0.bandwidth)
            }) else { throw TotusMediaError.unsupported("the chosen version is no longer offered") }
            let video = try await mediaPlaylist(variant.url, read: read)
            guard let group = variant.audioGroupID, let audioURL = audioRendition(of: group, in: variantSet) else {
                return TotusMediaSelection(video: video, audio: nil)
            }
            return TotusMediaSelection(video: video, audio: try await mediaPlaylist(audioURL, read: read))
        }
    }

    /// Only a manifest of one period, like the video list offers.
    static func dash(_ data: Data, manifestURL: URL, option: TotusMediaOption) throws -> TotusMediaSelection {
        let manifest = try TotusDASHManifestParser.parse(data, manifestURL: manifestURL)
        guard manifest.periods.count == 1, let period = manifest.periods.first else {
            throw TotusMediaError.unsupported("periods")
        }
        guard let video = period.representations.first(where: {
            $0.contentType == .video && matches(option, width: $0.width, height: $0.height, bandwidth: $0.bandwidth)
        }) else { throw TotusMediaError.unsupported("the chosen version is no longer offered") }
        let audio = period.representations
            .filter { $0.contentType == .audio }
            .max { $0.bandwidth < $1.bandwidth }
        return TotusMediaSelection(video: video.playlist, audio: audio?.playlist)
    }

    private static func matches(_ option: TotusMediaOption, width: Int?, height: Int?, bandwidth: Int) -> Bool {
        option.width == width && option.height == height && option.bandwidth == bandwidth
    }

    /// The group's default rendition with a playlist of its own, else its first one.
    private static func audioRendition(of group: String, in variantSet: TotusHLSMasterPlaylist) -> URL? {
        let renditions = variantSet.renditions.filter { $0.kind == .audio && $0.groupID == group && $0.url != nil }
        return (renditions.first(where: \.isDefault) ?? renditions.first)?.url
    }

    private static func mediaPlaylist(_ url: URL, read: Read) async throws -> TotusMediaPlaylist {
        guard case .media(let playlist) = try TotusHLSPlaylistParser.parse(try await read(url), baseURL: url) else {
            throw TotusMediaError.unsupported("nested master playlist")
        }
        return try complete(playlist)
    }

    private static func complete(_ playlist: TotusMediaPlaylist) throws -> TotusMediaPlaylist {
        guard playlist.isComplete else { throw TotusMediaError.unsupported("live") }
        guard !playlist.segments.isEmpty else { throw TotusMediaError.unsupported("no segments") }
        return playlist
    }
}
