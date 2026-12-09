// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared

/// The developer tools' switches in Settings. They are app-wide, stored in the default profile's prefs.
struct TotusDevToolsSettings {
    enum Keys {
        static let startsOnEveryPage = "totus.devTools.startsOnEveryPage"
        static let showsEntryButton = "totus.devTools.showsEntryButton"
        static let allowsWebInspector = "totus.devTools.allowsWebInspector"
    }

    static let startsOnEveryPageDefault = false
    static let showsEntryButtonDefault = true
    static let allowsWebInspectorDefault = false

    let prefs: Prefs?

    /// Eruda is added to every page as it starts loading, not only to tabs the developer tools were opened in.
    var startsOnEveryPage: Bool {
        prefs?.boolForKey(Keys.startsOnEveryPage) ?? Self.startsOnEveryPageDefault
    }

    /// Eruda shows its floating button on pages where it runs.
    var showsEntryButton: Bool {
        prefs?.boolForKey(Keys.showsEntryButton) ?? Self.showsEntryButtonDefault
    }

    /// Web views are inspectable from Safari's Develop menu on a connected Mac.
    var allowsWebInspector: Bool {
        prefs?.boolForKey(Keys.allowsWebInspector) ?? Self.allowsWebInspectorDefault
    }
}
