// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Network
import SiteImageView
import Storage
import UIKit

/// The tabs of one window, as profile changes need them.
@MainActor
protocol TotusProfileTabHosting: AnyObject {
    /// Saves the sessions of the profile's tabs and closes their web views, before its proxy changes.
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

enum TotusProxyCredentialChange: Equatable, Sendable {
    case keep
    case set(TotusProxyCredential)
    case remove
}

enum TotusProfileError: Error, Equatable {
    case cannotRemoveDefault
    case unavailable
    case missingProxy
}

/// Whether the profile list could be read. Until it is, no page or request can connect, so that none goes out
/// without its profile's proxy.
enum TotusProfileListState: Equatable, Sendable {
    case notLoaded
    case ready
    /// The list or the proxy passwords cannot be read before the device's first unlock. Nothing is shown: the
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

/// The profile list, each window's current profile, and each profile's proxy on its web views and URL sessions.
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
    private let credentials: TotusProxyCredentialStoring
    private let routes: TotusProxyRoutes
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
    private var unreadableCredentials: Set<UUID> = []
    private var observers: [NSObjectProtocol] = []
    private let isProtectedDataAvailable: @MainActor () -> Bool

    init(credentials: TotusProxyCredentialStoring = TotusKeychainProxyCredentialStore(),
         routes: TotusProxyRoutes = .shared,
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
        self.credentials = credentials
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

    /// Reads the profile list and sets every profile's proxy. The app calls this at launch, before it restores
    /// tabs or sends any request. A removed profile's records go from `closedTabs` too. The site images every
    /// profile shared in earlier versions are deleted. A list that cannot be read blocks every connection; it is
    /// read again when the device is unlocked and when the app comes to the foreground.
    func start(store: TotusProfileStoring, closedTabs: ClosedTabsStore? = nil) {
        self.store = store
        self.closedTabs = closedTabs
        siteImages.removeSharedCaches()
        loadProfiles()
        for profile in list.profiles {
            applyProxy(of: profile, forcingSessionReset: false)
        }
        guard observers.isEmpty else { return }
        observers = [UIApplication.protectedDataDidBecomeAvailableNotification,
                     UIApplication.willEnterForegroundNotification].map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.reloadCredentials() }
            }
        }
    }

    private func loadProfiles() {
        guard let store else { return }
        do {
            list = try store.load(recovering: credentials)
            libraries.update(with: list.profiles)
            listState = .ready
        } catch {
            listState = .failed(with: error, protectedDataAvailable: isProtectedDataAvailable())
            logger.log("The profile list could not be read, so nothing can connect: \(error)",
                       level: .warning,
                       category: .storage)
        }
    }

    /// Reads the list again if it could not be read, and the passwords that could not be read. The list and
    /// keychain may both have been protected before the device's first unlock.
    func reloadCredentials() async {
        if !isReady {
            await retryLoading()
            return
        }
        for profile in list.profiles where unreadableCredentials.contains(profile.id) {
            await changeProxy(of: profile)
        }
    }

    /// Reads the list again, and once it can be read, connects every profile through its proxy. Returns whether
    /// the list is ready.
    @discardableResult
    func retryLoading() async -> Bool {
        guard !isReady else { return true }
        loadProfiles()
        guard isReady else { return false }
        await didRecoverList()
        return true
    }

    /// Replaces a list that cannot be read with one that has only the default profile, without a proxy. Every
    /// other profile is deleted with its tabs and data, found on disk since the list cannot name them, and every
    /// proxy password goes. The old list is kept next to the new one.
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
        do {
            try credentials.removeAll()
        } catch {
            logger.log("Could not delete the proxy passwords: \(error)", level: .warning, category: .storage)
        }
        try store.moveListAside()
        try store.save(.initial)
        list = .initial
        libraries.update(with: list.profiles)
        listState = .ready
        await didRecoverList()
    }

    /// Windows whose profile the list does not name go back to the default profile, and every profile's pages
    /// come back through its proxy.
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
            await changeProxy(of: profile)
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

    /// Adds or replaces a profile. When its proxy or password changes, its web views are closed, the proxy is
    /// set with its old connections dropped, and the selected tabs come back. When what its pages may do or read
    /// changes (the fraudulent website warning, WebRTC, the fingerprint), its web views are closed and come back with
    /// the new setting.
    func save(_ profile: TotusProfile, credential: TotusProxyCredentialChange = .keep) async throws {
        guard let store, await retryLoading() else { throw TotusProfileError.unavailable }
        let previous = list.profile(withID: profile.id)
        var profile = profile
        var value: TotusProxyCredential?
        let removesProxy = profile.proxy == nil && previous?.proxy?.hasCredential == true
        switch credential {
        case .keep:
            if previous?.proxy?.hasCredential == true { profile.proxy?.hasCredential = true }
        case .set(let newValue):
            guard profile.proxy != nil else { throw TotusProfileError.missingProxy }
            value = newValue
            profile.proxy?.hasCredential = true
        case .remove:
            profile.proxy?.hasCredential = false
        }

        var updated = list
        updated.save(profile)
        if credential == .keep && !removesProxy {
            try store.save(updated)
            list = updated
        } else {
            do {
                list = try store.save(updated, setting: value, for: profile.id, credentials: credentials, logger: logger)
            } catch TotusProxyCredentialError.recoveryRequired {
                listState = .failed(with: TotusProxyCredentialError.recoveryRequired,
                                    protectedDataAvailable: isProtectedDataAvailable())
                for current in list.profiles {
                    applyProxy(of: current, forcingSessionReset: false)
                }
                for current in list.profiles {
                    await changeProxy(of: current)
                }
                throw TotusProxyCredentialError.recoveryRequired
            }
        }
        libraries.update(with: list.profiles)

        if previous == nil {
            applyProxy(of: profile, forcingSessionReset: false)
        } else if previous?.proxy != profile.proxy || credential != .keep {
            await changeProxy(of: profile)
        } else if let previous, TotusPagePolicy(previous) != TotusPagePolicy(profile) {
            await reloadWebViews(of: profile)
        }
        if let previous, previous.sharesBookmarks != profile.sharesBookmarks { refreshHomepages() }
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// The profile's proxy username and password, for its editor. Nil when it has none or the keychain cannot
    /// give it.
    func credential(forProfile profileID: UUID) -> TotusProxyCredential? {
        guard isReady, list.profile(withID: profileID)?.proxy?.hasCredential == true else { return nil }
        return try? credentials.credential(for: profileID)
    }

    /// Adds a profile with the settings, proxy and proxy password of `profileID`, but none of its data.
    @discardableResult
    func duplicate(_ profileID: UUID, named name: String) async throws -> TotusProfile? {
        guard let original = list.profile(withID: profileID) else { return nil }
        let copy = original.duplicate(named: name)
        if original.proxy?.hasCredential == true {
            guard let value = credential(forProfile: profileID) else { throw TotusProxyCredentialError.unreadable }
            try await save(copy, credential: .set(value))
        } else {
            try await save(copy)
        }
        return list.profile(withID: copy.id)
    }

    /// Closes the profile's tabs and deletes it with its website data, password and databases.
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
        unreadableCredentials.remove(profileID)
        closedTabs?.clearTabs(forProfile: profileID)

        do {
            try credentials.setCredential(nil, for: profileID)
        } catch {
            logger.log("Could not delete a profile's proxy password.", level: .warning, category: .storage)
        }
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

    // MARK: - Proxies

    private func changeProxy(of profile: TotusProfile) async {
        await reloadWebViews(of: profile) {
            guard let current = list.profile(withID: profile.id) else { return }
            applyProxy(of: current, forcingSessionReset: true)
        }
    }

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

    private func applyProxy(of profile: TotusProfile, forcingSessionReset: Bool) {
        let credential = self.credential(forProfile: profile.id)
        let route = isReady ? TotusProxyConfigurations.route(for: profile, credential: credential) : .blocked
        let configurations = TotusProxyConfigurations.configurations(for: route, credential: credential)
        if profile.proxy?.hasCredential == true, credential == nil {
            unreadableCredentials.insert(profile.id)
        } else {
            unreadableCredentials.remove(profile.id)
        }
        routes.setConfigurations(configurations, forProfile: profile.tabProfileID)
        dataStores.setProxyConfigurations(configurations,
                                          forProfile: profile.tabProfileID,
                                          forcingSessionReset: forcingSessionReset)
    }

    /// Every window's tabs, then the extensions, whose pages use the profile's proxy too.
    static func windowTabHosts() -> [TotusProfileTabHosting] {
        let windowManager: WindowManager = AppContainer.shared.resolve()
        let windows = windowManager.allWindowTabManagers().compactMap { $0 as? TotusProfileTabHosting }
        return windows + [TotusExtensionRuntime.shared]
    }
}
