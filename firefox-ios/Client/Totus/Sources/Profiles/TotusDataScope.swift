// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Whose data Settings > Data Management clears: one profile's, or every profile's and the data they share.
enum TotusDataScope: Equatable, Sendable {
    /// nil is the default profile.
    case profile(UUID?)
    case allProfiles

    /// One profile's data; the default profile's ID and nil are the same profile.
    static func only(_ profileID: UUID?) -> TotusDataScope {
        .profile(profileID == TotusProfile.defaultID ? nil : profileID)
    }

    /// The profiles of the list that the scope covers, in the list's order. A profile no longer in the list leaves
    /// the scope empty.
    func profiles(in profiles: [TotusProfile]) -> [TotusProfile] {
        switch self {
        case .allProfiles:
            return profiles
        case .profile(let profileID):
            return profiles.filter { $0.tabProfileID == profileID }
        }
    }

    func title(in profiles: [TotusProfile]) -> String {
        switch self {
        case .allProfiles:
            return TotusStrings.DataManagement.allProfiles
        case .profile:
            return self.profiles(in: profiles).first.map(TotusProfilesModel.displayName(of:))
                ?? TotusStrings.Profiles.defaultName
        }
    }

    /// The names of the profiles the scope covers, for the confirmation before clearing.
    func profileNames(in profiles: [TotusProfile]) -> String {
        let names = self.profiles(in: profiles).map(TotusProfilesModel.displayName(of:))
        return ListFormatter.localizedString(byJoining: names)
    }
}

/// Builds the clearables of Settings > Data Management for a scope.
@MainActor
enum TotusScopedClearables {
    /// Whether every profile shares the clearable's data, so that it is offered only when clearing all profiles.
    static func isShared(_ clearable: Clearable) -> Bool {
        clearable is DownloadedFilesClearable || clearable is TrackingProtectionClearable || clearable is SpotlightClearable
    }

    /// The clearables that do `clearable`'s work for each of the profiles: one per profile for history, cache,
    /// cookies and site data, and `clearable` itself for anything else.
    static func clearables(doing clearable: Clearable,
                           forProfiles profileIDs: [UUID?],
                           profile: Profile,
                           tabManager: TabManager,
                           dataStores: TotusWebsiteDataStores = .shared) -> [Clearable] {
        let store = { (profileID: UUID?) in dataStores.store(forProfile: profileID, isPrivate: false) }
        switch clearable {
        case is HistoryClearable:
            return profileIDs.map { HistoryClearable(profile: profile, tabManager: tabManager, totusProfileID: $0) }
        case is CacheClearable:
            return profileIDs.map { CacheClearable(dataStore: store($0), totusProfileID: $0) }
        case is CookiesClearable:
            return profileIDs.map { CookiesClearable(dataStore: store($0)) }
        case is SiteDataClearable:
            return profileIDs.map { SiteDataClearable(dataStore: store($0)) }
        default:
            return [clearable]
        }
    }
}
