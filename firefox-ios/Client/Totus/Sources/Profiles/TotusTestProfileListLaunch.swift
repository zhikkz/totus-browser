// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// What the UI tests start with, with `LaunchArguments.TotusTestDamagedProfileList`: a profile list that cannot be
/// read. Only the UI test app delegate reads it.
enum TotusTestProfileListLaunch {
    /// Replaces the list with text that is not a list, when `arguments` ask for it. Call it before the profile list
    /// is read. Returns whether they asked.
    @discardableResult
    static func damageList(arguments: [String], store: TotusProfileFileStore) throws -> Bool {
        guard arguments.contains(LaunchArguments.TotusTestDamagedProfileList) else { return false }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.fileURL, options: .atomic)
        return true
    }
}
