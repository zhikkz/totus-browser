// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The media found on one page load of a tab, in the order they were found, one candidate per URL. Once the page is
/// protected (受保护内容，不支持下载) it offers nothing and takes nothing more.
struct TotusPageMedia: Equatable, Sendable {
    static let defaultLimit = 100

    /// The most candidates kept; later ones are dropped.
    let limit: Int
    private(set) var candidates: [TotusMediaCandidate] = []
    /// The page feeds a player through MediaSource, whose segments are not one file to offer.
    private(set) var usesMediaSource = false
    /// The key system, or what showed DRM, when the page uses it; nil otherwise.
    private(set) var protection: String?

    init(limit: Int = TotusPageMedia.defaultLimit) {
        self.limit = max(0, limit)
    }

    var isProtected: Bool {
        protection != nil
    }

    /// Adds `candidate`, or what it adds to the one at the same URL. Returns whether anything changed.
    @discardableResult
    mutating func add(_ candidate: TotusMediaCandidate) -> Bool {
        guard protection == nil else { return false }
        if let index = candidates.firstIndex(where: { $0.url == candidate.url }) {
            let merged = candidates[index].merged(with: candidate)
            guard merged != candidates[index] else { return false }
            candidates[index] = merged
            return true
        }
        guard candidates.count < limit else { return false }
        candidates.append(candidate)
        return true
    }

    @discardableResult
    mutating func noteMediaSource() -> Bool {
        guard protection == nil, !usesMediaSource else { return false }
        usesMediaSource = true
        return true
    }

    /// Marks the page protected and drops every candidate. `reason` is the key system, or what showed DRM.
    @discardableResult
    mutating func markProtected(_ reason: String) -> Bool {
        guard protection == nil else { return false }
        protection = reason.isEmpty ? "drm" : reason
        candidates = []
        return true
    }
}
