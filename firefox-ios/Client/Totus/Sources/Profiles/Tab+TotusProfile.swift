// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

extension Tab {
    /// The ID of the tab's profile, which is the default profile's ID when `profileID` is nil.
    var totusProfileKey: UUID { profileID ?? TotusProfile.defaultID }
}
