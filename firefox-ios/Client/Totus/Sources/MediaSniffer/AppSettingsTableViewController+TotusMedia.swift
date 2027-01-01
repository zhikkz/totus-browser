// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

extension AppSettingsTableViewController {
    /// Settings > Video Downloads: whether Totus looks for videos on pages.
    func totusMediaSettings() -> [SettingSection] {
        guard let profile else { return [] }
        typealias Text = TotusStrings.Media
        let findsVideos = BoolSetting(
            prefs: profile.prefs,
            theme: currentTheme(),
            prefKey: TotusFeatureFlags.key(for: .mediaSniffing),
            defaultValue: TotusFeature.mediaSniffing.isEnabledByDefault,
            titleText: Text.findVideos,
            statusText: Text.findVideosStatus
        ) { _ in
            let windowManager: WindowManager = AppContainer.shared.resolve()
            TotusMediaScripts.shared.settingDidChange(tabs: windowManager.allWindowTabManagers().flatMap { $0.tabs })
        }
        return [SettingSection(title: NSAttributedString(string: Text.settingsTitle), children: [findsVideos])]
    }
}
