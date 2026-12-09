// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

extension AppSettingsTableViewController {
    /// Settings > Developer Tools: where Eruda starts, its floating button, and Safari's Web Inspector.
    func totusDeveloperToolsSettings() -> [SettingSection] {
        let devTools = TotusDevTools.shared
        guard let profile, devTools.isEnabled else { return [] }
        typealias Keys = TotusDevToolsSettings.Keys
        typealias Text = TotusStrings.DevTools.Settings
        let applyToOpenTabs: (Bool) -> Void = { _ in
            let windowManager: WindowManager = AppContainer.shared.resolve()
            devTools.settingsDidChange(tabs: windowManager.allWindowTabManagers().flatMap { $0.tabs })
        }
        let switches = [
            (Keys.startsOnEveryPage, TotusDevToolsSettings.startsOnEveryPageDefault, Text.everyPage, Text.everyPageStatus),
            (Keys.showsEntryButton, TotusDevToolsSettings.showsEntryButtonDefault, Text.entryButton,
             Text.entryButtonStatus),
            (Keys.allowsWebInspector, TotusDevToolsSettings.allowsWebInspectorDefault, Text.webInspector,
             Text.webInspectorStatus),
        ].map { key, defaultValue, title, status in
            BoolSetting(prefs: profile.prefs,
                        theme: currentTheme(),
                        prefKey: key,
                        defaultValue: defaultValue,
                        titleText: title,
                        statusText: status,
                        settingDidChange: applyToOpenTabs)
        }
        return [SettingSection(title: NSAttributedString(string: TotusStrings.DevTools.title), children: switches)]
    }
}
