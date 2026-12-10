// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Foundation

/// The profiles page in Settings: the list, its editor and what its buttons do.
@MainActor
final class TotusProfilesModel: ObservableObject {
    @Published private(set) var profiles: [TotusProfile]
    /// The profile being edited or added, shown in a sheet.
    @Published var editing: TotusProfileDraft?
    /// A failed save or deletion, shown in an alert.
    @Published var failure: String?

    private let manager: TotusProfileManager
    private let openTab: @MainActor (TotusProfile) -> Void
    private var subscription: AnyCancellable?

    init(manager: TotusProfileManager = .shared,
         notificationCenter: NotificationCenter = .default,
         openTab: @escaping @MainActor (TotusProfile) -> Void) {
        self.manager = manager
        self.openTab = openTab
        profiles = manager.profiles
        subscription = notificationCenter
            .publisher(for: TotusProfileManager.didChangeNotification, object: manager)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.profiles = manager.profiles }
            }
    }

    nonisolated static func displayName(of profile: TotusProfile) -> String {
        profile.name.isEmpty ? TotusStrings.Profiles.defaultName : profile.name
    }

    nonisolated static func proxySummary(of profile: TotusProfile) -> String {
        guard let proxy = profile.proxy else { return TotusStrings.Profiles.direct }
        let host = proxy.normalizedHost.contains(":") ? "[\(proxy.normalizedHost)]" : proxy.normalizedHost
        return "\(proxy.kind.displayName) · \(host):\(proxy.port)"
    }

    /// The first color no other profile has, so new profiles are told apart.
    var newProfileColor: TotusProfileColor {
        let used = Set(profiles.map(\.color))
        return TotusProfileColor.allCases.first { $0 != .gray && !used.contains($0) } ?? .blue
    }

    func add() {
        editing = TotusProfileDraft(profile: nil, credential: nil, newColor: newProfileColor)
    }

    func edit(_ profile: TotusProfile) {
        editing = TotusProfileDraft(profile: profile, credential: manager.credential(forProfile: profile.id))
    }

    /// Saves the draft and closes its editor. On failure the editor stays open.
    func save(_ draft: TotusProfileDraft) async {
        guard draft.isValid else { return }
        do {
            try await manager.save(draft.profile(), credential: draft.credentialChange)
            editing = nil
        } catch {
            failure = TotusStrings.Profiles.saveFailed
        }
    }

    func duplicate(_ profile: TotusProfile) async {
        let name = String(format: TotusStrings.Profiles.copyName, Self.displayName(of: profile))
        do {
            try await manager.duplicate(profile.id, named: name)
        } catch {
            failure = TotusStrings.Profiles.saveFailed
        }
    }

    func remove(_ profile: TotusProfile) async {
        do {
            try await manager.remove(profile.id)
        } catch {
            failure = TotusStrings.Profiles.removeFailed
        }
    }

    func openNewTab(in profile: TotusProfile) {
        openTab(profile)
    }
}

extension TotusProxySettings.Kind {
    var displayName: String {
        switch self {
        case .http: return "HTTP"
        case .https: return "HTTPS"
        case .socks5: return "SOCKS5"
        }
    }
}
