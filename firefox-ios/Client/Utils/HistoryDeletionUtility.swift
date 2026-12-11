// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit
import Shared
import Glean

enum HistoryDeletionUtilityDateOptions: String, CaseIterable {
    case lastHour
    case lastTwentyFourHours
    case lastSevenDays
    case lastFourWeeks
    case allTime
}

protocol HistoryDeletionProtocol {
    @MainActor
    func deleteHistoryFrom(_ dateOption: HistoryDeletionUtilityDateOptions,
                           completion: @Sendable @escaping @MainActor (HistoryDeletionUtilityDateOptions) -> Void)
}

final class HistoryDeletionUtility: HistoryDeletionProtocol, Sendable {
    private let profile: Profile
    private let gleanWrapper: GleanWrapper
#if TOTUS
    // TOTUS: the Totus profile whose history is deleted; nil is the default profile.
    private let totusProfileID: UUID?

    init(with profile: Profile, totusProfileID: UUID? = nil, gleanWrapper: GleanWrapper = DefaultGleanWrapper()) {
        self.profile = profile
        self.totusProfileID = totusProfileID
        self.gleanWrapper = gleanWrapper
    }
#else
    init(with profile: Profile, gleanWrapper: GleanWrapper = DefaultGleanWrapper()) {
        self.profile = profile
        self.gleanWrapper = gleanWrapper
    }
#endif

    // MARK: Interface
    @MainActor
    func deleteHistoryFrom(
        _ dateOption: HistoryDeletionUtilityDateOptions,
        completion: @Sendable @escaping @MainActor (HistoryDeletionUtilityDateOptions) -> Void
    ) {
        deleteWKWebsiteDataSince(dateOption, for: WKWebsiteDataStore.allWebsiteDataTypes())
        // For efficiency, we'll delete data in parallel, which is why closures are
        // not encloning each subsequent call
        deleteProfileHistorySince(dateOption) { result in
            self.clearRecentlyClosedTabs(using: dateOption)
            DispatchQueue.main.async {
                completion(dateOption)
            }
        }

        deleteProfileMetadataSince(dateOption)

        HistoryDeletionUtilityTelemetry().clearedHistory(dateOption)
    }

    // MARK: - Date based deletion functions
    @MainActor
    private func deleteWKWebsiteDataSince(
        _ dateOption: HistoryDeletionUtilityDateOptions,
        for types: Set<String>
    ) {
        guard let date = dateFor(dateOption, requiringAllTimeAsPresent: false) else { return }

#if TOTUS
        // TOTUS: the website data of the profile whose history is deleted.
        let dataStore = TotusWebsiteDataStores.shared.store(forProfile: totusProfileID, isPrivate: false)
#else
        let dataStore = WKWebsiteDataStore.default()
#endif
        dataStore.removeData(
            ofTypes: types,
            modifiedSince: date,
            completionHandler: { }
        )
    }

    private func deleteProfileHistorySince(
        _ dateOption: HistoryDeletionUtilityDateOptions,
        completion: @Sendable @escaping (Bool?) -> Void
    ) {
#if TOTUS
        // TOTUS: the history of the profile whose history is deleted.
        let places = profile.totusHistory(forProfile: totusProfileID)
#else
        let places = profile.places
#endif
        switch dateOption {
        case .allTime:
            places.deleteEverythingHistory().uponQueue(.global()) { result in
                completion(result.isSuccess)
            }
        default:
            guard let date = dateFor(dateOption) else { return }
            places.deleteVisitsBetween(date).uponQueue(.global()) { result in
                completion(result.isSuccess)
            }
        }
    }

    private func deleteProfileMetadataSince(_ dateOption: HistoryDeletionUtilityDateOptions) {
        guard let date = dateFor(dateOption) else { return }
        let dateInMilliseconds = date.toMillisecondsSince1970()

#if TOTUS
        // TOTUS: the history of the profile whose history is deleted.
        profile.totusHistory(forProfile: totusProfileID).deleteHistoryMetadata(since: dateInMilliseconds) { _ in }
#else
        profile.places.deleteHistoryMetadata(since: dateInMilliseconds) { _ in }
#endif
    }

    func deleteHistoryMetadataOlderThan(_ dateOption: HistoryDeletionUtilityDateOptions) {
        guard let date = dateFor(dateOption) else { return }
        let dateInMilliseconds = date.toMillisecondsSince1970()
#if TOTUS
        // TOTUS: the history of the profile whose history is deleted.
        let places = profile.totusHistory(forProfile: totusProfileID)
        places.deleteHistoryMetadataOlderThan(olderThan: dateInMilliseconds).uponQueue(.global()) { _ in }
#else
        self.profile.places.deleteHistoryMetadataOlderThan(olderThan: dateInMilliseconds).uponQueue(.global()) { _ in }
#endif
    }

    private func clearRecentlyClosedTabs(using dateOption: HistoryDeletionUtilityDateOptions) {
#if TOTUS
        // TOTUS: only the closed tabs of the profile whose history is deleted.
        switch dateOption {
        case .allTime:
            profile.recentlyClosedTabs.clearTabs(forProfile: totusProfileID)
        default:
            guard let date = dateFor(dateOption) else { return }

            profile.recentlyClosedTabs.removeTabsFromDate(date, forProfile: totusProfileID)
        }
#else
        switch dateOption {
        case .allTime:
            profile.recentlyClosedTabs.clearTabs()
        default:
            guard let date = dateFor(dateOption) else { return }

            profile.recentlyClosedTabs.removeTabsFromDate(date)
        }
#endif
    }

    // MARK: - Helper functions

    public func deletionReferenceValue(for dateOption: HistoryDeletionUtilityDateOptions) -> Int64 {
        return dateFor(dateOption)?.toMillisecondsSince1970() ?? Int64.max
    }

    private func dateFor(
        _ dateOption: HistoryDeletionUtilityDateOptions,
        requiringAllTimeAsPresent: Bool = true
    ) -> Date? {
        switch dateOption {
        case .lastHour:
            return Calendar.current.date(byAdding: .hour, value: -1, to: Date())
        case .lastTwentyFourHours:
            return Calendar.current.date(byAdding: .hour, value: -24, to: Date())
        case .lastSevenDays:
            return Calendar.current.date(byAdding: .day, value: -7, to: Date())
        case .lastFourWeeks:
            return Calendar.current.date(byAdding: .day, value: -28, to: Date())
        case .allTime:
            let pastReferenceDate = Date(timeIntervalSinceReferenceDate: 0)
            return requiringAllTimeAsPresent ? Date() : pastReferenceDate
        }
    }
}
