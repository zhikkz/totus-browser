// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Storage
import UIKit

/// The history databases of the profiles other than the default, which keeps the app's own `Profile.places`. A
/// profile's database is `places.db` in its directory, opened on first use; it also holds the profile's own
/// bookmarks (`TotusProfileLibraries`). All of them close while the app is in the background, like the app's own
/// databases, and reopen when it is active again.
final class TotusProfilePlaces: @unchecked Sendable {
    static let shared = TotusProfilePlaces()
    static let fileName = "places.db"

    private let lock = NSLock()
    private let notificationCenter: NotificationCenter
    private let placesNotifications = NotificationCenter()
    private var databases: [UUID: (places: RustPlaces, directory: URL)] = [:]
    private var removed: Set<UUID> = []
    private var isSuspended = false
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

    /// The database of a profile other than the default, under `rootPath`, the app's profile directory. A removed
    /// profile gets one that is never opened, so nothing can write its history again.
    func places(forProfile profileID: UUID, rootPath: String) -> RustPlaces {
        lock.withLock { () -> RustPlaces in
            if let database = databases[profileID] { return database.places }
            let directory = TotusProfileFileStore(rootPath: rootPath).directory
                .appendingPathComponent(profileID.uuidString, isDirectory: true)
            let places = RustPlaces(databasePath: directory.appendingPathComponent(Self.fileName).path,
                                    notificationCenter: placesNotifications)
            guard !removed.contains(profileID) else { return places }
            databases[profileID] = (places, directory)
            if !isSuspended {
                Self.open(places, in: directory)
            }
            return places
        }
    }

    /// Closes the database of a profile that is being deleted, before its directory goes.
    func removeProfile(_ profileID: UUID) {
        let places: RustPlaces? = lock.withLock {
            removed.insert(profileID)
            return databases.removeValue(forKey: profileID)?.places
        }
        _ = places?.forceClose()
    }

    func suspend() {
        let all: [RustPlaces] = lock.withLock {
            isSuspended = true
            return databases.values.map { $0.places }
        }
        all.forEach { _ = $0.forceClose() }
    }

    func resume() {
        let all: [(places: RustPlaces, directory: URL)] = lock.withLock {
            isSuspended = false
            return Array(databases.values)
        }
        all.forEach { Self.open($0.places, in: $0.directory) }
    }

    private static func open(_ places: RustPlaces, in directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = places.reopenIfClosed()
    }
}

extension Profile {
    /// The history of the profile of `TotusWindowContext.window`, or else of the active profile, for history the
    /// UI shows or changes outside a particular tab.
    var totusHistory: RustPlaces {
        totusHistory(forProfile: TotusProfileRoutes.shared.profileID(inWindow: nil))
    }

    /// The history of a profile; nil is the default profile, whose history is `places`.
    func totusHistory(forProfile profileID: UUID?, databases: TotusProfilePlaces = .shared) -> RustPlaces {
        guard let profileID, profileID != TotusProfile.defaultID else { return places }
        return databases.places(forProfile: profileID, rootPath: files.rootPath)
    }
}
