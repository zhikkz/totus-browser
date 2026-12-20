// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import MozillaAppServices
import Storage

/// One value for each profile, made on first use. nil is the default profile.
final class TotusPerProfile<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID: Value] = [:]

    func value(forProfile profileID: UUID?, make: (UUID?) -> Value) -> Value {
        let profileID = profileID == TotusProfile.defaultID ? nil : profileID
        return lock.withLock { () -> Value in
            let key = profileID ?? TotusProfile.defaultID
            if let value = values[key] { return value }
            let value = make(profileID)
            values[key] = value
            return value
        }
    }

    /// The value of the profile of `TotusWindowContext.window`, or else of the active profile.
    func valueForActiveProfile(routes: TotusProfileRoutes = .shared, make: (UUID?) -> Value) -> Value {
        value(forProfile: routes.profileID(inWindow: nil), make: make)
    }

    var allValues: [Value] {
        lock.withLock { Array(values.values) }
    }
}

/// Recent searches, kept in the history of the profile the window uses when they are added or read. Without a
/// window, that of `TotusWindowContext.window`, or else the active profile.
struct TotusActiveProfileHistory: HistoryHandler {
    let profile: Profile
    var window: WindowUUID?
    var routes: TotusProfileRoutes = .shared
    var databases: TotusProfilePlaces = .shared

    private var history: RustPlaces {
        profile.totusHistory(forProfile: routes.profileID(inWindow: window), databases: databases)
    }

    func applyObservation(visitObservation: VisitObservation,
                          completion: @Sendable @escaping (Result<Void, any Error>) -> Void) {
        history.applyObservation(visitObservation: visitObservation, completion: completion)
    }

    func getMostRecentSearchHistoryMetadata(
        limit: Int32,
        completion: @Sendable @escaping (Result<[HistoryMetadata], any Error>) -> Void
    ) {
        history.getMostRecentSearchHistoryMetadata(limit: limit, completion: completion)
    }

    func noteHistoryMetadata(for searchTerm: String,
                             and urlString: String,
                             completion: @Sendable @escaping (Result<(), any Error>) -> Void) {
        history.noteHistoryMetadata(for: searchTerm, and: urlString, completion: completion)
    }

    func deleteSearchHistoryMetadata(completion: @escaping @Sendable (Result<(), any Error>) -> Void) {
        history.deleteSearchHistoryMetadata(completion: completion)
    }
}

/// Records each tab's visits in the history of the tab's profile. Each profile has its own recorder, so a page
/// just recorded in one profile is still recorded when another profile opens it.
final class TotusProfileVisitRecorder: RecordVisitObserving, @unchecked Sendable {
    private let recorders = TotusPerProfile<RecordVisitObserving>()
    private let makeRecorder: (UUID?) -> RecordVisitObserving

    convenience init(profile: Profile) {
        self.init { RecordVisitObservationManager(historyHandler: profile.totusHistory(forProfile: $0)) }
    }

    /// - Parameter makeRecorder: the recorder for a profile; nil is the default profile.
    init(makeRecorder: @escaping (UUID?) -> RecordVisitObserving) {
        self.makeRecorder = makeRecorder
    }

    /// Records a visit of a tab in the default profile.
    func recordVisit(visitObservation: VisitObservation, isPrivateTab: Bool) {
        recordVisit(visitObservation: visitObservation, isPrivateTab: isPrivateTab, profileID: nil)
    }

    func recordVisit(visitObservation: VisitObservation, isPrivateTab: Bool, profileID: UUID?) {
        recorders.value(forProfile: profileID, make: makeRecorder)
            .recordVisit(visitObservation: visitObservation, isPrivateTab: isPrivateTab)
    }

    func resetRecording() {
        recorders.allValues.forEach { $0.resetRecording() }
    }
}
