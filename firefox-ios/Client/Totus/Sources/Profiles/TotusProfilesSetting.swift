// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// The Settings row that opens the profiles page.
final class TotusProfilesSetting: Setting {
    private let manager: TotusProfileManager
    private let libraryContents: @MainActor (UUID) async -> TotusLibraryContents
    private let offersFingerprint: Bool
    private let openTab: @MainActor (TotusProfile, URL?) -> Void

    override var accessoryView: UIImageView? {
        guard let theme else { return nil }
        return SettingDisclosureUtility.buildDisclosureIndicator(theme: theme)
    }

    override var style: UITableViewCell.CellStyle { .value1 }

    override var status: NSAttributedString? {
        NSAttributedString(string: String(manager.profiles.count))
    }

    override var accessibilityIdentifier: String? { TotusProfilesIdentifiers.setting }

    init(theme: Theme,
         manager: TotusProfileManager = .shared,
         libraryContents: @escaping @MainActor (UUID) async -> TotusLibraryContents = { _ in TotusLibraryContents() },
         offersFingerprint: Bool = false,
         openTab: @escaping @MainActor (TotusProfile, URL?) -> Void) {
        self.manager = manager
        self.libraryContents = libraryContents
        self.offersFingerprint = offersFingerprint
        self.openTab = openTab
        super.init(title: NSAttributedString(string: TotusStrings.Profiles.title,
                                             attributes: [.foregroundColor: theme.colors.textPrimary]))
    }

    override func onClick(_ navigationController: UINavigationController?) {
        let model = TotusProfilesModel(manager: manager,
                                       libraryContents: libraryContents,
                                       offersFingerprint: offersFingerprint,
                                       openTab: openTab)
        navigationController?.pushViewController(TotusProfilesViewController(model: model), animated: true)
    }
}

extension AppSettingsTableViewController {
    /// Settings > Profiles. Opening a tab there closes Settings to show it.
    func totusProfileSettings() -> [SettingSection] {
        guard let profile else { return [] }
        let flags = TotusFeatureFlags(prefs: profile.prefs)
        guard flags.isEnabled(.profiles) else { return [] }
        let setting = TotusProfilesSetting(theme: currentTheme(),
                                           libraryContents: { await profile.totusOwnLibraryContents(ofProfile: $0) },
                                           offersFingerprint: flags.isEnabled(.fingerprint)
        ) { [weak self] selected, url in
            self?.tabManager?.totusOpenNewTab(inProfile: selected.tabProfileID,
                                              request: url.map { PrivilegedRequest(url: $0) as URLRequest })
            self?.settingsDelegate?.didFinish()
        }
        return [SettingSection(children: [setting])]
    }
}

extension TabManager {
    /// Opens and selects a new tab in the profile, which becomes the window's current profile.
    @discardableResult
    func totusOpenNewTab(inProfile profileID: UUID?,
                         request: URLRequest? = nil,
                         profiles: TotusProfileManager = .shared) -> Tab {
        profiles.didSelectTab(ofProfile: profileID, in: windowUUID)
        let tab = addTab(request, afterTab: nil, isPrivate: false)
        selectTab(tab)
        return tab
    }
}
