// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// One version of a video to choose: an HLS variant or media playlist, or a DASH video representation.
struct TotusMediaOption: Codable, Equatable, Sendable {
    let width: Int?
    let height: Int?
    /// Bits per second; 0 when the playlist does not say.
    let bandwidth: Int
    /// The audio comes from a playlist or representation of its own, which only a remux joins to the video.
    let hasSeparateAudio: Bool
}

/// What a candidate turned out to be once its playlist or manifest was read.
enum TotusMediaInspection: Equatable, Sendable {
    /// A whole file, downloaded as it is.
    case file
    /// The versions to choose from, best first, and the length in seconds when the playlist gives it.
    case options([TotusMediaOption], duration: Double?)
    /// 受保护内容，不支持下载: DRM, or encryption other than standard AES-128. Nothing of it is read further.
    case protected(String)
    case live
    case unsupported(String)
    case failed(String)
}

/// Reads the playlist or manifest of a candidate, only when the person asks, through the tab's profile. An HLS
/// master playlist's best variant is read too, as only its media playlist shows how the segments are encrypted.
struct TotusMediaInspector: Sendable {
    typealias Fetch = @MainActor @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The largest playlist or manifest read.
    static let maximumSize = 16 << 20

    private let fetch: Fetch
    private let page: URL?

    /// `page` is the page that plays the media, whose origin goes in the Referer header as WebKit would send it.
    init(page: URL?, fetch: @escaping Fetch) {
        self.page = page
        self.fetch = fetch
    }

    @MainActor
    func inspect(_ candidate: TotusMediaCandidate) async -> TotusMediaInspection {
        do {
            switch candidate.kind {
            case .file:
                return .file
            case .hls:
                return try await inspectHLS(candidate.url)
            case .dash:
                let data = try await read(candidate.url)
                return try inspectDASH(data, url: candidate.url)
            }
        } catch let error as TotusMediaError {
            return Self.inspection(for: error)
        } catch {
            return .failed(String(describing: error))
        }
    }

    static func inspection(for error: TotusMediaError) -> TotusMediaInspection {
        switch error {
        case .protectedContent(let marker):
            return .protected(marker)
        case .unsupported("live"):
            return .live
        case .unsupported(let reason):
            return .unsupported(reason)
        case .notAPlaylist:
            return .unsupported("not a playlist")
        case .malformed(let reason):
            return .failed(reason)
        }
    }

    /// The Referer of a request for `target` made by `page` under WebKit's default policy,
    /// strict-origin-when-cross-origin; nil when none is sent.
    static func referer(page: URL?, target: URL) -> String? {
        guard let page,
              let pageScheme = page.scheme?.lowercased(),
              pageScheme == "http" || pageScheme == "https",
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        else { return nil }
        if pageScheme == "https", target.scheme?.lowercased() != "https" {
            return nil
        }
        components.user = nil
        components.password = nil
        components.fragment = nil
        if Self.origin(of: page) != Self.origin(of: target) {
            components.path = "/"
            components.query = nil
        }
        return components.url?.absoluteString
    }

    // MARK: - HLS

    @MainActor
    private func inspectHLS(_ url: URL) async throws -> TotusMediaInspection {
        let data = try await read(url)
        switch try TotusHLSPlaylistParser.parse(data, baseURL: url) {
        case .media(let playlist):
            guard playlist.isComplete else { return .live }
            let option = TotusMediaOption(width: nil, height: nil, bandwidth: 0, hasSeparateAudio: false)
            return .options([option], duration: playlist.duration)
        case .master(let variantSet):
            let ranked = variantSet.variants.sorted {
                Self.isBetter(($0.width, $0.height), $0.bandwidth, than: ($1.width, $1.height), $1.bandwidth)
            }
            guard let best = ranked.first else {
                return .unsupported("no variants")
            }
            let bestData = try await read(best.url)
            guard case .media(let playlist) = try TotusHLSPlaylistParser.parse(bestData, baseURL: best.url) else {
                return .unsupported("nested master playlist")
            }
            guard playlist.isComplete else { return .live }
            let separateAudioGroups = Set(variantSet.renditions.filter { $0.kind == .audio && $0.url != nil }
                .map(\.groupID))
            let options = ranked.map { variant in
                TotusMediaOption(width: variant.width,
                                 height: variant.height,
                                 bandwidth: variant.bandwidth,
                                 hasSeparateAudio: variant.audioGroupID.map { separateAudioGroups.contains($0) } ?? false)
            }
            return .options(options, duration: playlist.duration)
        }
    }

    // MARK: - DASH

    private func inspectDASH(_ data: Data, url: URL) throws -> TotusMediaInspection {
        let manifest = try TotusDASHManifestParser.parse(data, manifestURL: url)
        guard manifest.periods.count == 1, let period = manifest.periods.first else {
            return .unsupported("periods")
        }
        let hasAudio = period.representations.contains { $0.contentType == .audio }
        let options = period.representations
            .filter { $0.contentType == .video }
            .sorted { Self.isBetter(($0.width, $0.height), $0.bandwidth, than: ($1.width, $1.height), $1.bandwidth) }
            .map {
                TotusMediaOption(width: $0.width, height: $0.height, bandwidth: $0.bandwidth, hasSeparateAudio: hasAudio)
            }
        guard !options.isEmpty else { return .unsupported("no video") }
        return .options(options, duration: manifest.duration)
    }

    // MARK: - Reading

    @MainActor
    private func read(_ url: URL) async throws -> Data {
        guard TotusMediaURL.isFetchable(url) else {
            throw TotusMediaError.unsupported("not http")
        }
        var request = URLRequest(url: url)
        if let referer = Self.referer(page: page, target: url) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        let (data, response) = try await fetch(request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw TotusMediaError.malformed("HTTP \(status)")
        }
        guard data.count <= Self.maximumSize else {
            throw TotusMediaError.malformed("larger than \(Self.maximumSize) bytes")
        }
        return data
    }

    /// More pixels first, then more bits per second.
    static func isBetter(_ size: (width: Int?, height: Int?),
                         _ bandwidth: Int,
                         than otherSize: (width: Int?, height: Int?),
                         _ otherBandwidth: Int) -> Bool {
        let pixels = (size.width ?? 0) * (size.height ?? 0)
        let otherPixels = (otherSize.width ?? 0) * (otherSize.height ?? 0)
        return pixels != otherPixels ? pixels > otherPixels : bandwidth > otherBandwidth
    }

    private static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }
}
