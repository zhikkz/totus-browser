// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import Storage
import UIKit

import class MozillaAppServices.BookmarkItemData
import class MozillaAppServices.BookmarkNodeData
import enum MozillaAppServices.BookmarkRoots

/// Which bookmarks, pinned sites and reading list each profile uses: its own, unless it is a profile other than
/// the default set to share the default profile's. Read from any thread; the profile manager keeps it current.
final class TotusProfileLibraries: @unchecked Sendable {
    static let shared = TotusProfileLibraries()

    private let lock = NSLock()
    private var sharing: Set<UUID> = []

    /// Called whenever the profile list changes.
    func update(with profiles: [TotusProfile]) {
        let sharing = Set(profiles.filter { !$0.isDefault && $0.sharesBookmarks }.map(\.id))
        lock.withLock { self.sharing = sharing }
    }

    /// The profile whose library `profileID` uses; nil is the default profile's.
    func owner(forProfile profileID: UUID?) -> UUID? {
        guard let profileID, profileID != TotusProfile.defaultID else { return nil }
        return lock.withLock { sharing.contains(profileID) } ? nil : profileID
    }

    /// Whether `profileID` uses a library of its own rather than the default profile's.
    func hasOwnLibrary(_ profileID: UUID?) -> Bool {
        owner(forProfile: profileID) != nil
    }
}

/// The pinned sites and reading lists of the profiles other than the default, which keeps the app's own. They are
/// `browser.db` and `ReadingList.db` in the profile's directory, opened on first use, closed while the app is in
/// the background and opened again when it is active, like the app's own databases.
final class TotusProfileLibraryStores: @unchecked Sendable {
    static let shared = TotusProfileLibraryStores()

    private struct Stores {
        let database: BrowserDB
        let readingListDatabase: BrowserDB
        let pinnedSites: PinnedSites
        let readingList: ReadingList
    }

    private let lock = NSLock()
    private let notificationCenter: NotificationCenter
    private var stores: [UUID: Stores] = [:]
    private var removed: Set<UUID> = []
    private var observers: [NSObjectProtocol] = []

    init(notificationCenter: NotificationCenter = .default) {
        self.notificationCenter = notificationCenter
        let suspend: @Sendable (Notification) -> Void = { [weak self] _ in self?.suspend() }
        observers = [
            notificationCenter.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                           object: nil,
                                           queue: nil,
                                           using: suspend),
            notificationCenter.addObserver(forName: UIApplication.willTerminateNotification,
                                           object: nil,
                                           queue: nil,
                                           using: suspend),
            notificationCenter.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                           object: nil,
                                           queue: nil) { [weak self] _ in self?.resume() },
        ]
    }

    deinit {
        observers.forEach { notificationCenter.removeObserver($0) }
    }

    func pinnedSites(forProfile profileID: UUID, rootPath: String, prefs: Prefs) -> PinnedSites {
        stores(forProfile: profileID, rootPath: rootPath, prefs: prefs).pinnedSites
    }

    func readingList(forProfile profileID: UUID, rootPath: String, prefs: Prefs) -> ReadingList {
        stores(forProfile: profileID, rootPath: rootPath, prefs: prefs).readingList
    }

    /// Closes the databases of a profile that is being deleted, before its directory goes. What is still asked of
    /// them afterwards goes to a temporary directory.
    func removeProfile(_ profileID: UUID) {
        let closing: Stores? = lock.withLock {
            removed.insert(profileID)
            return stores.removeValue(forKey: profileID)
        }
        closing?.database.forceClose()
        closing?.readingListDatabase.forceClose()
    }

    func suspend() {
        let all: [Stores] = lock.withLock { Array(stores.values) }
        all.forEach {
            $0.database.forceClose()
            $0.readingListDatabase.forceClose()
        }
    }

    func resume() {
        let all: [Stores] = lock.withLock { Array(stores.values) }
        all.forEach {
            $0.database.reopenIfClosed()
            $0.readingListDatabase.reopenIfClosed()
        }
    }

    private func stores(forProfile profileID: UUID, rootPath: String, prefs: Prefs) -> Stores {
        lock.withLock { () -> Stores in
            if let existing = stores[profileID] { return existing }
            let directory: URL
            if removed.contains(profileID) {
                directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("totus-removed-profile", isDirectory: true)
                    .appendingPathComponent(profileID.uuidString, isDirectory: true)
            } else {
                directory = TotusProfileFileStore(rootPath: rootPath).directory
                    .appendingPathComponent(profileID.uuidString, isDirectory: true)
            }
            let files = TotusDirectoryFileAccessor(rootPath: directory.path)
            let database = BrowserDB(filename: "browser.db", schema: BrowserSchema(), files: files)
            let readingListDatabase = BrowserDB(filename: "ReadingList.db", schema: ReadingListSchema(), files: files)
            let made = Stores(database: database,
                              readingListDatabase: readingListDatabase,
                              pinnedSites: BrowserDBSQLite(database: database, prefs: prefs),
                              readingList: SQLiteReadingList(db: readingListDatabase))
            if !removed.contains(profileID) {
                stores[profileID] = made
            }
            return made
        }
    }
}

struct TotusDirectoryFileAccessor: FileAccessor, Sendable {
    var rootPath: String
}

extension Profile {
    /// The bookmarks of the window's profile. Without a window, of the profile of `TotusWindowContext.window`, or
    /// else of the active profile.
    func totusBookmarks(inWindow window: WindowUUID?, routes: TotusProfileRoutes = .shared) -> RustPlaces {
        totusBookmarks(forProfile: routes.profileID(inWindow: window))
    }

    /// The bookmarks a profile uses (nil is the default profile): those of its own places.db, which also holds its
    /// history, or the default profile's.
    func totusBookmarks(forProfile profileID: UUID?,
                        libraries: TotusProfileLibraries = .shared,
                        databases: TotusProfilePlaces = .shared) -> RustPlaces {
        totusHistory(forProfile: libraries.owner(forProfile: profileID), databases: databases)
    }

    func totusPinnedSites(inWindow window: WindowUUID?, routes: TotusProfileRoutes = .shared) -> PinnedSites {
        totusPinnedSites(forProfile: routes.profileID(inWindow: window))
    }

    func totusPinnedSites(forProfile profileID: UUID?,
                          libraries: TotusProfileLibraries = .shared,
                          stores: TotusProfileLibraryStores = .shared) -> PinnedSites {
        guard let owner = libraries.owner(forProfile: profileID) else { return pinnedSites }
        return stores.pinnedSites(forProfile: owner, rootPath: files.rootPath, prefs: prefs)
    }

    func totusReadingList(inWindow window: WindowUUID?, routes: TotusProfileRoutes = .shared) -> ReadingList {
        totusReadingList(forProfile: routes.profileID(inWindow: window))
    }

    func totusReadingList(forProfile profileID: UUID?,
                          libraries: TotusProfileLibraries = .shared,
                          stores: TotusProfileLibraryStores = .shared) -> ReadingList {
        guard let owner = libraries.owner(forProfile: profileID) else { return readingList }
        return stores.readingList(forProfile: owner, rootPath: files.rootPath, prefs: prefs)
    }
}

/// The bookmarks of a window's profile at the time of each call, for what keeps a bookmarks handler while the
/// window switches profiles. Without a window, of the profile of `TotusWindowContext.window`, or else of the
/// active profile.
struct TotusWindowBookmarks: BookmarksHandler {
    let profile: Profile
    var window: WindowUUID?

    private var places: RustPlaces { profile.totusBookmarks(inWindow: window) }

    func getRecentBookmarks(limit: UInt, completion: @Sendable @escaping ([BookmarkItemData]) -> Void) {
        places.getRecentBookmarks(limit: limit, completion: completion)
    }

    func getBookmarksTree(rootGUID: GUID,
                          recursive: Bool,
                          completion: @Sendable @escaping (Result<BookmarkNodeData?, any Error>) -> Void) {
        places.getBookmarksTree(rootGUID: rootGUID, recursive: recursive, completion: completion)
    }

    func getBookmarksTree(rootGUID: GUID, recursive: Bool) -> Deferred<Maybe<BookmarkNodeData?>> {
        places.getBookmarksTree(rootGUID: rootGUID, recursive: recursive)
    }

    func countBookmarksInTrees(folderGuids: [GUID], completion: @Sendable @escaping (Result<Int, Error>) -> Void) {
        places.countBookmarksInTrees(folderGuids: folderGuids, completion: completion)
    }

    func updateBookmarkNode(guid: GUID, parentGUID: GUID?, position: UInt32?, title: String?, url: String?) -> Success {
        places.updateBookmarkNode(guid: guid, parentGUID: parentGUID, position: position, title: title, url: url)
    }

    func updateBookmarkNode(guid: GUID,
                            parentGUID: GUID?,
                            position: UInt32?,
                            title: String?,
                            url: String?,
                            completion: @Sendable @escaping (Result<Void, any Error>) -> Void) {
        places.updateBookmarkNode(guid: guid,
                                  parentGUID: parentGUID,
                                  position: position,
                                  title: title,
                                  url: url,
                                  completion: completion)
    }

    func deleteBookmarkNode(guid: GUID) -> Success {
        places.deleteBookmarkNode(guid: guid)
    }

    func isBookmarked(url: String, completion: @escaping @Sendable (Result<Bool, Error>) -> Void) {
        places.isBookmarked(url: url, completion: completion)
    }
}

/// The pinned sites a profile uses at the time of each call, for what keeps them while the profile's setting can
/// change: its own, or the default profile's.
struct TotusProfilePinnedSites: PinnedSites {
    let profile: Profile
    let profileID: UUID?
    var libraries: TotusProfileLibraries = .shared
    var stores: TotusProfileLibraryStores = .shared

    private var pinnedSites: PinnedSites {
        profile.totusPinnedSites(forProfile: profileID, libraries: libraries, stores: stores)
    }

    func remove(pinnedSite site: Site) async throws {
        try await pinnedSites.remove(pinnedSite: site)
    }

    func removeFromPinnedTopSites(_ site: Site) -> Success {
        pinnedSites.removeFromPinnedTopSites(site)
    }

    func addPinnedTopSite(_ site: Site) -> Success {
        pinnedSites.addPinnedTopSite(site)
    }

    func getPinnedTopSites() -> Deferred<Maybe<Cursor<Site>>> {
        pinnedSites.getPinnedTopSites()
    }

    func isPinnedTopSite(_ url: String) -> Deferred<Maybe<Bool>> {
        pinnedSites.isPinnedTopSite(url)
    }

    func addPinnedTopSite(_ site: Site, completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        pinnedSites.addPinnedTopSite(site, completion: completion)
    }
}

/// What a profile's own library holds, which deleting the profile deletes too.
struct TotusLibraryContents: Equatable, Sendable {
    var bookmarks = 0
    var pinnedSites = 0
    var readingList = 0

    var isEmpty: Bool { bookmarks == 0 && pinnedSites == 0 && readingList == 0 }
}

extension Profile {
    /// What the profile's own library holds, whether it uses that library or shares the default profile's now.
    func totusOwnLibraryContents(ofProfile profileID: UUID,
                                 databases: TotusProfilePlaces = .shared,
                                 stores: TotusProfileLibraryStores = .shared) async -> TotusLibraryContents {
        guard profileID != TotusProfile.defaultID else { return TotusLibraryContents() }
        let places = totusHistory(forProfile: profileID, databases: databases)
        let pinnedSites = stores.pinnedSites(forProfile: profileID, rootPath: files.rootPath, prefs: prefs)
        let readingList = stores.readingList(forProfile: profileID, rootPath: files.rootPath, prefs: prefs)
        let roots = [BookmarkRoots.MobileFolderGUID] + BookmarkRoots.DesktopRoots.sorted()
        let bookmarks: Int = await withCheckedContinuation { continuation in
            places.countBookmarksInTrees(folderGuids: roots) { continuation.resume(returning: (try? $0.get()) ?? 0) }
        }
        let pinned: Int = await withCheckedContinuation { continuation in
            pinnedSites.getPinnedTopSites().upon { continuation.resume(returning: $0.successValue?.count ?? 0) }
        }
        let reading: Int = await withCheckedContinuation { continuation in
            readingList.getAvailableRecords().upon { continuation.resume(returning: $0.successValue?.count ?? 0) }
        }
        return TotusLibraryContents(bookmarks: bookmarks, pinnedSites: pinned, readingList: reading)
    }
}
