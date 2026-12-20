// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import SiteImageView
import Storage
import UIKit

/// The tabs of one window, as profile changes need them.
@MainActor
protocol TotusProfileTabHosting: AnyObject {
    /// Saves the sessions of the profile's tabs and closes their web views, before its page settings change.
    func totusTearDownWebViews(ofProfile profileID: UUID?) async
    /// Brings back the selected tab's web view if it belongs to the profile.
    func totusRestoreSelectedTab(ofProfile profileID: UUID?)
    /// Closes every tab of the profile.
    func totusRemoveTabs(ofProfile profileID: UUID) async
    /// Clears the back and forward lists of the profile's tabs, as clearing its history does.
    func totusClearTabsHistory(ofProfile profileID: UUID?)
    /// The profiles of the window's tabs, other than the default profile.
    func totusTabProfileIDs() -> Set<UUID>
}

enum TotusProfileError: Error, Equatable {
    case cannotRemoveDefault
    case unavailable
}

/// Pages and requests wait for a usable profile list.
enum TotusProfileListState: Equatable, Sendable {
    case notLoaded
    case ready
    case needsNetworkConsent
    /// The list cannot be read before the device's first unlock. Nothing is shown: the
    /// list is read again once the device is unlocked.
    case waitingForUnlock
    /// A newer version of the app wrote the list. Only that version can read it.
    case newerVersion
    /// The list cannot be read. The user can try again or reset the profiles.
    case damaged

    /// What the state is after the list failed to load with `error`.
    static func failed(with error: Error, protectedDataAvailable: Bool) -> TotusProfileListState {
        if let listError = error as? TotusProfileListError, case .newerVersion = listError { return .newerVersion }
        return protectedDataAvailable ? .damaged : .waitingForUnlock
    }
}

/// The profile list, each window’s current profile and their isolated web views and sessions.
@MainActor
final class TotusProfileManager {
    static let shared = TotusProfileManager()

    static let didChangeNotification = Notification.Name("TotusProfileManagerDidChange")
    /// Posted when the tab tray switched a window to another profile; `userInfo` holds the window under
    /// `WindowUUID.userInfoKey`.
    static let didSwitchWindowProfileNotification = Notification.Name("TotusProfileManagerDidSwitchWindowProfile")
    /// Posted when `listState` changes.
    static let listStateDidChangeNotification = Notification.Name("TotusProfileManagerListStateDidChange")

    private(set) var list = TotusProfileList.initial
    private(set) var listState = TotusProfileListState.notLoaded {
        didSet {
            guard listState != oldValue else { return }
            notificationCenter.post(name: Self.listStateDidChangeNotification, object: self)
        }
    }
    private var store: TotusProfileStoring?
    private var isReady: Bool { listState == .ready }
    private var closedTabs: ClosedTabsStore?
    private let routes: TotusProfileRoutes
    private let dataStores: TotusWebsiteDataStores
    private let historyDatabases: TotusProfilePlaces
    private let libraries: TotusProfileLibraries
    private let libraryStores: TotusProfileLibraryStores
    private let siteImages: TotusSiteImageStores
    private let requestCaches: TotusRequestCaches
    private let notificationCenter: NotificationCenter
    private let logger: Logger
    private let tabHosts: @MainActor () -> [TotusProfileTabHosting]
    private var currentProfileIDs: [WindowUUID: UUID] = [:]
    /// The window that became active last.
    private(set) var activeWindow: WindowUUID?
    private var traysShowingAllProfiles: Set<WindowUUID> = []
    private var observers: [NSObjectProtocol] = []
    private let isProtectedDataAvailable: @MainActor () -> Bool

    init(routes: TotusProfileRoutes = .shared,
         dataStores: TotusWebsiteDataStores = .shared,
         historyDatabases: TotusProfilePlaces = .shared,
         libraries: TotusProfileLibraries = .shared,
         libraryStores: TotusProfileLibraryStores = .shared,
         siteImages: TotusSiteImageStores = .shared,
         requestCaches: TotusRequestCaches = .shared,
         notificationCenter: NotificationCenter = .default,
         logger: Logger = DefaultLogger.shared,
         isProtectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         tabHosts: @escaping @MainActor () -> [TotusProfileTabHosting] = TotusProfileManager.windowTabHosts) {
        self.routes = routes
        self.dataStores = dataStores
        self.historyDatabases = historyDatabases
        self.libraries = libraries
        self.libraryStores = libraryStores
        self.siteImages = siteImages
        self.requestCaches = requestCaches
        self.notificationCenter = notificationCenter
        self.logger = logger
        self.isProtectedDataAvailable = isProtectedDataAvailable
        self.tabHosts = tabHosts
    }

    var profiles: [TotusProfile] { list.profiles }

    /// Read before tabs and downloads are restored. Retry after unlock or when returning to the foreground.
    func start(store: TotusProfileStoring, closedTabs: ClosedTabsStore? = nil) {
        self.store = store
        self.closedTabs = closedTabs
        siteImages.removeSharedCaches()
        loadProfiles()
        for profile in list.profiles {
            setAccess(for: profile)
        }
        guard observers.isEmpty else { return }
        observers = [UIApplication.protectedDataDidBecomeAvailableNotification,
                     UIApplication.willEnterForegroundNotification].map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in _ = await self?.retryLoading() }
            }
        }
    }

    private func loadProfiles() {
        guard let store else { return }
        do {
            list = try store.load()
            guard !list.needsNetworkConsent else {
                listState = .needsNetworkConsent
                return
            }
            libraries.update(with: list.profiles)
            listState = .ready
        } catch {
            listState = .failed(with: error, protectedDataAvailable: isProtectedDataAvailable())
            logger.log("The profile list could not be read, so nothing can connect: \(error)",
                       level: .warning,
                       category: .storage)
        }
    }

    func allowSystemNetworking() async throws {
        guard let store, listState == .needsNetworkConsent else { return }
        var updated = list
        updated.needsNetworkConsent = false
        try store.save(updated)
        list = updated
        libraries.update(with: list.profiles)
        listState = .ready
        await didRecoverList()
    }

    @discardableResult
    func retryLoading() async -> Bool {
        guard !isReady else { return true }
        guard listState != .needsNetworkConsent else { return false }
        loadProfiles()
        guard isReady else { return false }
        await didRecoverList()
        return true
    }

    /// Replaces an unreadable list, preserving its file and deleting non-default profiles and their data.
    func resetProfiles() async throws {
        guard let store, listState == .damaged else { throw TotusProfileError.unavailable }
        var profileIDs = Set(try store.profileIDsWithData())
        profileIDs.formUnion(await dataStores.profileIDsWithWebsiteData())
        for host in tabHosts() {
            profileIDs.formUnion(host.totusTabProfileIDs())
        }
        profileIDs.remove(TotusProfile.defaultID)
        for profileID in profileIDs {
            for host in tabHosts() {
                await host.totusRemoveTabs(ofProfile: profileID)
            }
            await deleteData(ofProfile: profileID, store: store)
        }
        try store.moveListAside()
        try store.save(.initial)
        list = .initial
        libraries.update(with: list.profiles)
        listState = .ready
        await didRecoverList()
    }

    /// Restore blocked tabs only after their profile is available.
    private func didRecoverList() async {
        for (window, profileID) in currentProfileIDs {
            let known = list.profile(forTab: profileID)?.tabProfileID
            guard known != profileID else { continue }
            currentProfileIDs[window] = known
            routes.setProfileID(known, inWindow: window)
        }
        if let active = routes.activeProfileID, list.profile(withID: active) == nil {
            routes.activeProfileID = nil
        }
        for profile in list.profiles {
            await reloadWebViews(of: profile) {
                guard list.profile(withID: profile.id) != nil else { return }
                setAccess(for: profile)
            }
        }
        refreshHomepages()
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    // MARK: - Current profile

    /// The profile new tabs in the window belong to: that of the tab last selected there. nil is the default.
    func currentProfileID(in window: WindowUUID) -> UUID? {
        currentProfileIDs[window]
    }

    /// Called when a window selects a tab: its profile becomes the window's current profile and, as the window
    /// in use, the profile of requests not made for a particular tab. When that is another profile, the homepage
    /// fetches its bookmarks and top sites again.
    func didSelectTab(ofProfile profileID: UUID?, in window: WindowUUID) {
        let profileID = isReady ? list.profile(forTab: profileID)?.tabProfileID : profileID
        let changed = currentProfileIDs[window] != profileID
        currentProfileIDs[window] = profileID
        routes.setProfileID(profileID, inWindow: window)
        if changed { refreshHomepages() }
    }

    /// The homepage, which each window keeps for all its tabs, shows the bookmarks and top sites of the window's
    /// profile: it fetches them again.
    private func refreshHomepages() {
        notificationCenter.post(name: .BookmarksUpdated, object: self)
        notificationCenter.post(name: .TopSitesUpdated, object: self)
    }

    /// The window's profile becomes the active one, for requests and data no window can be found for.
    func windowDidBecomeActive(_ window: WindowUUID) {
        activeWindow = window
        routes.activateWindow(window)
    }

    func windowDidClose(_ window: WindowUUID) {
        if activeWindow == window { activeWindow = nil }
        currentProfileIDs[window] = nil
        traysShowingAllProfiles.remove(window)
        routes.removeWindow(window)
    }

    // MARK: - Tab tray

    /// Whether the window's tab tray lists the tabs of every profile, rather than those of its current profile.
    func trayShowsAllProfiles(in window: WindowUUID) -> Bool {
        traysShowingAllProfiles.contains(window)
    }

    func setTrayShowsAllProfiles(_ showsAll: Bool, in window: WindowUUID) {
        if showsAll {
            traysShowingAllProfiles.insert(window)
        } else {
            traysShowingAllProfiles.remove(window)
        }
    }

    /// The name of the window's current profile, as the user sees it.
    func currentProfileName(in window: WindowUUID) -> String {
        let profile = list.profile(withID: currentProfileID(in: window) ?? TotusProfile.defaultID)
        return profile.map(TotusProfilesModel.displayName(of:)) ?? TotusStrings.Profiles.defaultName
    }

    /// Tells the window that its current profile was switched from the tab tray, so that it says which it is in.
    func announceSwitch(in window: WindowUUID) {
        notificationCenter.post(name: Self.didSwitchWindowProfileNotification,
                                object: self,
                                userInfo: [WindowUUID.userInfoKey: window])
    }

    // MARK: - Editing

    /// Whether the profile's pages warn of fraudulent websites. A profile not in the list warns.
    func warnsOfFraudulentWebsites(inProfile profileID: UUID?) -> Bool {
        list.profile(withID: profileID ?? TotusProfile.defaultID)?.warnsOfFraudulentWebsites ?? true
    }

    func pagePolicy(inProfile profileID: UUID?) -> TotusPagePolicy {
        list.profile(withID: profileID ?? TotusProfile.defaultID).map(TotusPagePolicy.init) ?? .unknownProfile
    }

    /// Recreate the web views only when the profile’s page settings change.
    func save(_ profile: TotusProfile) async throws {
        guard let store, await retryLoading() else { throw TotusProfileError.unavailable }
        let previous = list.profile(withID: profile.id)
        var updated = list
        updated.save(profile)
        try store.save(updated)
        list = updated
        libraries.update(with: list.profiles)

        if let previous {
            if TotusPagePolicy(previous) != TotusPagePolicy(profile) {
                await reloadWebViews(of: profile)
            }
        } else {
            setAccess(for: profile)
        }
        if let previous, previous.sharesBookmarks != profile.sharesBookmarks { refreshHomepages() }
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// Copy the settings without copying any browsing data.
    @discardableResult
    func duplicate(_ profileID: UUID, named name: String) async throws -> TotusProfile? {
        guard let original = list.profile(withID: profileID) else { return nil }
        let copy = original.duplicate(named: name)
        try await save(copy)
        return list.profile(withID: copy.id)
    }

    /// Closes the profile's tabs and deletes it with its website data and databases.
    func remove(_ profileID: UUID) async throws {
        guard profileID != TotusProfile.defaultID else { throw TotusProfileError.cannotRemoveDefault }
        guard let store, await retryLoading() else { throw TotusProfileError.unavailable }
        guard list.profile(withID: profileID) != nil else { return }

        var updated = list
        updated.remove(profileID)
        try store.save(updated)
        list = updated
        libraries.update(with: list.profiles)
        // A tab opened while its tabs close belongs to the default profile.
        let windowsInProfile = currentProfileIDs.filter { $0.value == profileID }.keys
        for window in windowsInProfile {
            currentProfileIDs[window] = nil
            routes.setProfileID(nil, inWindow: window)
        }
        if !windowsInProfile.isEmpty { refreshHomepages() }
        if routes.activeProfileID == profileID {
            routes.activeProfileID = nil
        }
        for host in tabHosts() {
            await host.totusRemoveTabs(ofProfile: profileID)
        }
        await deleteData(ofProfile: profileID, store: store)
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// Deletes what a profile that is gone left behind. Its tabs must be closed first.
    private func deleteData(ofProfile profileID: UUID, store: TotusProfileStoring) async {
        routes.removeProfile(profileID)
        closedTabs?.clearTabs(forProfile: profileID)

        do {
            try await dataStores.removeData(forProfile: profileID)
        } catch {
            logger.log("Could not delete a profile's website data: \(error)", level: .warning, category: .storage)
        }
        historyDatabases.removeProfile(profileID)
        libraryStores.removeProfile(profileID)
        siteImages.clear(profileID: profileID)
        requestCaches.clear(profileID: profileID)
        TotusMediaDownloads.shared.removeTasks(ofProfile: profileID)
        do {
            try store.removeData(for: profileID)
        } catch {
            logger.log("Could not delete a profile's databases: \(error)", level: .warning, category: .storage)
        }
    }

    // MARK: - Web views

    /// Closes the web views of the profiles, makes the change, and brings back their selected tabs' web views: for a
    /// change to what runs in their pages, such as their extensions. IDs of profiles that do not exist are skipped.
    func reloadWebViews(ofProfiles profileIDs: Set<UUID>, after change: () -> Void) async {
        let profiles = list.profiles.filter { profileIDs.contains($0.id) }
        let hosts = tabHosts()
        for profile in profiles {
            for host in hosts {
                await host.totusTearDownWebViews(ofProfile: profile.tabProfileID)
            }
        }
        change()
        for profile in profiles {
            for host in hosts {
                host.totusRestoreSelectedTab(ofProfile: profile.tabProfileID)
            }
        }
    }

    /// Closes the profile's web views, makes the change, and brings back the selected tabs' web views.
    private func reloadWebViews(of profile: TotusProfile, after change: () -> Void = {}) async {
        let hosts = tabHosts()
        for host in hosts {
            await host.totusTearDownWebViews(ofProfile: profile.tabProfileID)
        }
        change()
        for host in hosts {
            host.totusRestoreSelectedTab(ofProfile: profile.tabProfileID)
        }
    }

    private func setAccess(for profile: TotusProfile) {
        routes.setAvailable(isReady, forProfile: profile.tabProfileID)
        dataStores.setAvailable(isReady, forProfile: profile.tabProfileID)
    }

    /// Every window's tabs, then the extension pages.
    static func windowTabHosts() -> [TotusProfileTabHosting] {
        let windowManager: WindowManager = AppContainer.shared.resolve()
        let windows = windowManager.allWindowTabManagers().compactMap { $0 as? TotusProfileTabHosting }
        return windows + [TotusExtensionRuntime.shared]
    }
}
