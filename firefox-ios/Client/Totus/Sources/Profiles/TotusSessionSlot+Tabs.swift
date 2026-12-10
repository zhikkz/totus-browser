// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

extension TotusSessionSlot {
    /// Sessions for requests made for a tab (documents, Wallet passes), one for each profile, through its proxy.
    static let tabRequests = TotusSessionSlot(makeConfiguration: { URLSessionConfiguration.ephemeralMPTCP })
}
