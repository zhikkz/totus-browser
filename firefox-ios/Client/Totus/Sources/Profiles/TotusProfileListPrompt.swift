// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import UIKit

/// What the app says while the profile list cannot be read, and what the user can do about it.
struct TotusProfileListPrompt: Equatable {
    enum Action: Equatable {
        case allowNetworking
        case stayOffline
        case retry
        case reset
    }

    let title: String
    let message: String
    let actions: [Action]

    /// Nil when nothing is shown: the list is ready, or cannot be read before the device's first unlock.
    init?(state: TotusProfileListState) {
        switch state {
        case .needsNetworkConsent:
            self.init(title: TotusStrings.ProfileList.networkTitle,
                      message: TotusStrings.ProfileList.networkMessage,
                      actions: [.stayOffline, .allowNetworking])
        case .newerVersion:
            self.init(title: TotusStrings.ProfileList.title,
                      message: TotusStrings.ProfileList.newerVersion,
                      actions: [.retry])
        case .damaged:
            self.init(title: TotusStrings.ProfileList.title,
                      message: TotusStrings.ProfileList.damaged,
                      actions: [.retry, .reset])
        case .notLoaded, .ready, .waitingForUnlock:
            return nil
        }
    }

    init(title: String, message: String, actions: [Action]) {
        self.title = title
        self.message = message
        self.actions = actions
    }
}

enum TotusProfileListIdentifiers {
    static let retry = "TotusProfileList.Retry"
    static let reset = "TotusProfileList.Reset"
    static let resetCancel = "TotusProfileList.ResetCancel"
    static let resetConfirm = "TotusProfileList.ResetConfirm"
    static let resetFailedOK = "TotusProfileList.ResetFailedOK"
}

/// The page a tab shows instead of one that cannot load while the profile list blocks every connection.
enum TotusProfileListBlockedPage {
    static let errorDomain = "TotusProfileList"

    struct Content: Equatable {
        let title: String
        let message: String
        /// Set once the list can be read: the page then opens the address it stood in for.
        let opensOriginalPage: Bool
    }

    /// The error a failed page load is shown as, or nil when the list does not block connections.
    static func error(for state: TotusProfileListState) -> NSError? {
        guard state != .ready else { return nil }
        return NSError(domain: errorDomain,
                       code: 1,
                       userInfo: [NSLocalizedDescriptionKey: TotusStrings.ProfileList.pageTitle])
    }

    static func content(for state: TotusProfileListState) -> Content {
        let message: String
        switch state {
        case .ready:
            return Content(title: TotusStrings.ProfileList.pageTitle, message: "", opensOriginalPage: true)
        case .notLoaded, .waitingForUnlock:
            message = TotusStrings.ProfileList.pageWaiting
        case .needsNetworkConsent:
            message = TotusStrings.ProfileList.networkMessage
        case .newerVersion:
            message = TotusStrings.ProfileList.newerVersion
        case .damaged:
            message = TotusStrings.ProfileList.pageDamaged
        }
        return Content(title: TotusStrings.ProfileList.pageTitle, message: message, opensOriginalPage: false)
    }

    /// The address `url` stood in for, when it is the page a tab showed while the list blocked every connection.
    static func originalURL(ofPage url: URL?) -> URL? {
        guard let internalURL = InternalURL(url),
              internalURL.isErrorPage,
              let components = URLComponents(url: internalURL.url, resolvingAgainstBaseURL: false),
              components.queryItems?.first(where: { $0.name == "domain" })?.value == errorDomain
        else { return nil }
        return internalURL.originalURLFromErrorPage
    }
}

/// Shows the prompt over the window in use, one at a time, whenever the list's state changes, a window comes to the
/// foreground or a tab shows the blocked page while the list cannot be read.
@MainActor
final class TotusProfileListPrompter {
    static let shared = TotusProfileListPrompter()

    private let manager: TotusProfileManager
    private let notificationCenter: NotificationCenter
    private let logger: Logger
    /// The prompt, or the alert that follows from it, while it is on screen.
    private weak var shownAlert: UIViewController?
    /// Set while the list is read again or reset: the prompt waits for the outcome.
    private var isBusy = false
    private var observers: [NSObjectProtocol] = []

    init(manager: TotusProfileManager = .shared,
         notificationCenter: NotificationCenter = .default,
         logger: Logger = DefaultLogger.shared) {
        self.manager = manager
        self.notificationCenter = notificationCenter
        self.logger = logger
    }

    func start() {
        guard observers.isEmpty else { return }
        observers = [TotusProfileManager.listStateDidChangeNotification, UIScene.didActivateNotification].map {
            notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showIfNeeded() }
            }
        }
    }

    func showIfNeeded() {
        guard !isBusy,
              !Self.isOnScreen(shownAlert),
              let prompt = TotusProfileListPrompt(state: manager.listState),
              let presenter = Self.topViewController() else { return }
        let alert = AlertController(title: prompt.title, message: prompt.message, preferredStyle: .alert)
        for action in prompt.actions {
            switch action {
            case .stayOffline:
                alert.addAction(UIAlertAction(title: TotusStrings.ProfileList.stayOffline, style: .cancel))
            case .allowNetworking:
                let title = TotusStrings.ProfileList.allowNetworking
                let allow = UIAlertAction(title: title, style: .default) { [weak self] _ in
                    self?.allowNetworking()
                }
                alert.addAction(allow)
            case .retry:
                let retry = UIAlertAction(title: TotusStrings.ProfileList.retry, style: .default) { [weak self] _ in
                    self?.retry()
                }
                alert.addAction(retry, accessibilityIdentifier: TotusProfileListIdentifiers.retry)
            case .reset:
                let reset = UIAlertAction(title: TotusStrings.ProfileList.reset, style: .destructive) { [weak self] _ in
                    self?.confirmReset()
                }
                alert.addAction(reset, accessibilityIdentifier: TotusProfileListIdentifiers.reset)
            }
        }
        present(alert, on: presenter)
    }

    private func allowNetworking() {
        isBusy = true
        Task {
            do {
                try await manager.allowSystemNetworking()
            } catch {
                logger.log("Could not save network choice: \(error)", level: .warning, category: .storage)
            }
            isBusy = false
            showIfNeeded()
        }
    }

    private func retry() {
        isBusy = true
        Task {
            await manager.retryLoading()
            isBusy = false
            showIfNeeded()
        }
    }

    /// Asks before resetting. Cancelling goes back to the prompt.
    private func confirmReset() {
        guard let presenter = Self.topViewController() else { return }
        let alert = AlertController(title: TotusStrings.ProfileList.resetTitle,
                                    message: TotusStrings.ProfileList.resetMessage,
                                    preferredStyle: .alert)
        let cancel = UIAlertAction(title: TotusStrings.Profiles.cancel, style: .cancel) { [weak self] _ in
            self?.showIfNeeded()
        }
        alert.addAction(cancel, accessibilityIdentifier: TotusProfileListIdentifiers.resetCancel)
        let reset = UIAlertAction(title: TotusStrings.ProfileList.resetConfirm, style: .destructive) { [weak self] _ in
            self?.reset()
        }
        alert.addAction(reset, accessibilityIdentifier: TotusProfileListIdentifiers.resetConfirm)
        present(alert, on: presenter)
    }

    private func reset() {
        isBusy = true
        Task {
            do {
                try await manager.resetProfiles()
                isBusy = false
            } catch {
                logger.log("The profiles could not be reset: \(error)", level: .warning, category: .storage)
                isBusy = false
                showResetFailure()
            }
        }
    }

    private func showResetFailure() {
        guard let presenter = Self.topViewController() else { return }
        let alert = AlertController(title: TotusStrings.ProfileList.resetFailed, message: nil, preferredStyle: .alert)
        let ok = UIAlertAction(title: TotusStrings.Profiles.ok, style: .default) { [weak self] _ in
            self?.showIfNeeded()
        }
        alert.addAction(ok, accessibilityIdentifier: TotusProfileListIdentifiers.resetFailedOK)
        present(alert, on: presenter)
    }

    private func present(_ alert: UIViewController, on presenter: UIViewController) {
        shownAlert = alert
        presenter.present(alert, animated: true)
    }

    /// Whether `alert` is presented and not on its way out, as after one of its buttons was tapped.
    private static func isOnScreen(_ alert: UIViewController?) -> Bool {
        guard let alert else { return false }
        return alert.presentingViewController != nil && !alert.isBeingDismissed
    }

    /// The view controller on top in the window of the scene in use.
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
