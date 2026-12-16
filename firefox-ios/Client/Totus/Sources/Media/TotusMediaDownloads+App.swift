// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import UIKit

/// The app's video downloads: every request goes through the task's profile (its proxy and cookies) with the tab's
/// User-Agent and the page's Referer, and the joined file goes into Downloads.
extension TotusMediaDownloads {
    enum AppError: Swift.Error, Equatable {
        /// The task's profile was deleted.
        case profileGone
    }

    static let shared = TotusMediaDownloads(store: .standard, makeRunner: appRunner)

    private static var observers: [NSObjectProtocol] = []

    /// Reads the saved tasks once the profile list is ready, and runs them only while the app is in the foreground.
    static func start(notificationCenter: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        shared.setInForeground(UIApplication.shared.applicationState != .background)
        observers = [
            notificationCenter.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                           object: nil,
                                           queue: .main) { _ in
                MainActor.assumeIsolated { shared.setInForeground(false) }
            },
            notificationCenter.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                           object: nil,
                                           queue: .main) { _ in
                MainActor.assumeIsolated {
                    loadIfProfilesAreReady()
                    shared.setInForeground(true)
                }
            },
            notificationCenter.addObserver(forName: TotusProfileManager.listStateDidChangeNotification,
                                           object: nil,
                                           queue: .main) { _ in
                MainActor.assumeIsolated { loadIfProfilesAreReady() }
            },
        ]
        loadIfProfilesAreReady()
    }

    private static func loadIfProfilesAreReady() {
        guard TotusProfileManager.shared.listState == .ready else { return }
        shared.load()
    }

    /// Documents/Downloads, where the app's other downloads go.
    static func downloadsFolder() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Downloads", isDirectory: true)
    }

    static func appRunner(_ task: TotusMediaTask, folder: URL) async throws -> Prepared {
        let profileID = task.profileID ?? TotusProfile.defaultID
        guard profileID == TotusProfile.defaultID
                || TotusProfileManager.shared.profiles.contains(where: { $0.id == profileID })
        else { throw AppError.profileGone }
        let store = TotusWebsiteDataStores.shared.store(forProfile: task.profileID, isPrivate: task.isPrivate)
        let context = TotusTabRequestContext(profileID: task.profileID,
                                             isPrivate: task.isPrivate,
                                             cookieStore: store.httpCookieStore,
                                             userAgent: .tab(customUserAgent: task.customUserAgent),
                                             page: task.page)
        let configuration = URLSessionConfiguration.ephemeralMPTCP
        let setup = await TotusTabRequests.shared.configure(configuration, for: context)
        let session = URLSession(configuration: configuration)
        let fetcher = TotusTabSegmentFetcher(session: session, setup: setup, page: task.page)
        let downloads = try downloadsFolder()
        let runner = TotusMediaTaskRunner(read: { try await fetcher.data(for: TotusMediaResource(url: $0)) },
                                          fetcher: fetcher,
                                          folder: folder,
                                          downloads: downloads)
        return Prepared(runner: runner) {
            await setup.cookies.writeBack()
            session.finishTasksAndInvalidate()
        }
    }
}
