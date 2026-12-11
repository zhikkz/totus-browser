// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

extension BrowserViewController {
    /// Says which profile the window switched to, after a tab of another profile was chosen in the tab tray.
    func totusSayProfileSwitch(notificationWindowUUID: WindowUUID?) {
        guard notificationWindowUUID == windowUUID else { return }
        let name = TotusProfileManager.shared.currentProfileName(in: windowUUID)
        showPlainToast(message: String(format: TotusStrings.Profiles.traySwitched, name))
    }
}
