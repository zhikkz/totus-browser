// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Foundation

/// What the video list of a tab shows: the media its page plays, and what each candidate turned out to be once the
/// person had it read. A playlist that shows DRM marks the whole page protected.
@MainActor
final class TotusMediaListModel: ObservableObject {
    enum Status: Equatable {
        case notRead
        case reading
        case read(TotusMediaInspection)
    }

    @Published private(set) var media: TotusPageMedia
    @Published private(set) var statuses: [URL: Status] = [:]
    private let inspect: @MainActor (TotusMediaCandidate) async -> TotusMediaInspection
    private let markProtected: @MainActor (String) -> TotusPageMedia

    /// `markProtected` marks the tab's page protected and returns its media then.
    init(media: TotusPageMedia,
         inspect: @escaping @MainActor (TotusMediaCandidate) async -> TotusMediaInspection,
         markProtected: @escaping @MainActor (String) -> TotusPageMedia) {
        self.media = media
        self.inspect = inspect
        self.markProtected = markProtected
    }

    func status(of candidate: TotusMediaCandidate) -> Status {
        if candidate.kind == .file { return .read(.file) }
        return statuses[candidate.url] ?? .notRead
    }

    /// The page's media changed, or a new page started: what was read of a candidate the page no longer has goes.
    func update(_ media: TotusPageMedia) {
        self.media = media
        let urls = Set(media.candidates.map(\.url))
        statuses = statuses.filter { urls.contains($0.key) }
    }

    func read(_ candidate: TotusMediaCandidate) async {
        guard candidate.kind != .file, status(of: candidate) == .notRead,
              media.candidates.contains(where: { $0.url == candidate.url })
        else { return }
        statuses[candidate.url] = .reading
        let inspection = await inspect(candidate)
        if case .protected(let marker) = inspection {
            update(markProtected(marker))
            return
        }
        guard media.candidates.contains(where: { $0.url == candidate.url }) else { return }
        statuses[candidate.url] = .read(inspection)
    }
}
