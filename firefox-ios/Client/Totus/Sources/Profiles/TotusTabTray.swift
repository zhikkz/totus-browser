// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Redux
import Shared
import SiteImageView

/// The profile a tab tray cell names, when the tray lists the tabs of every profile.
struct TotusTabProfileMark: Hashable, Sendable {
    let name: String
    let color: TotusProfileColor
}

/// What a window's tab tray lists: the tabs of one profile, or those of every profile.
enum TotusTrayProfileChoice: Equatable {
    case allProfiles
    case profile(UUID)
}

/// Sent with a `TabPanelViewAction` by the tray's profile menu, once it changed what the tray lists.
enum TotusTabPanelActionType: ActionType {
    case profileChoiceChanged
}

/// The tab manager actions of the tab tray that only touch the tabs it lists.
@MainActor
protocol TotusTabTrayHosting: AnyObject {
    /// Closes the tabs of the mode that the tray lists, as `removeAllTabs(isPrivateMode:)` closes all of them.
    func totusRemoveAllTrayTabs(isPrivateMode: Bool)
}

enum TotusTabOrder {
    /// Where the items at `from` and `to` in `visible`, some of `all` in the same order, are in `all`.
    static func indices<Item: AnyObject>(from: Int, to: Int, of visible: [Item], in all: [Item]) -> (from: Int, to: Int)? {
        guard let fromItem = visible[safe: from],
              let toItem = visible[safe: to],
              let fromIndex = all.firstIndex(where: { $0 === fromItem }),
              let toIndex = all.firstIndex(where: { $0 === toItem })
        else { return nil }
        return (fromIndex, toIndex)
    }
}

extension TotusProfileManager {
    /// Whether windows show only the tabs of their current profile: when there is more than one profile.
    var separatesTabsByProfile: Bool { list.profiles.count > 1 }

    /// The profile the tab is listed under: the default profile, for one no longer in the list.
    func listedProfileID(of tab: Tab) -> UUID {
        let id = tab.totusProfileKey
        return list.profile(withID: id) == nil ? TotusProfile.defaultID : id
    }

    func currentProfileKey(in window: WindowUUID) -> UUID {
        currentProfileID(in: window) ?? TotusProfile.defaultID
    }

    /// Those of the tabs that belong to the window's current profile, in their order.
    func currentProfileTabs(_ tabs: [Tab], in window: WindowUUID) -> [Tab] {
        guard separatesTabsByProfile else { return tabs }
        let current = currentProfileKey(in: window)
        return tabs.filter { listedProfileID(of: $0) == current }
    }

    /// Those of the tabs that the window's tab tray lists.
    func trayTabs(_ tabs: [Tab], in window: WindowUUID) -> [Tab] {
        trayShowsAllProfiles(in: window) ? tabs : currentProfileTabs(tabs, in: window)
    }

    /// The profile the window's tray names on the tab: only while it lists the tabs of every profile.
    func trayMark(of tab: Tab, in window: WindowUUID) -> TotusTabProfileMark? {
        guard separatesTabsByProfile,
              trayShowsAllProfiles(in: window),
              let profile = list.profile(withID: listedProfileID(of: tab))
        else { return nil }
        return TotusTabProfileMark(name: TotusProfilesModel.displayName(of: profile), color: profile.color)
    }

    func trayChoice(in window: WindowUUID) -> TotusTrayProfileChoice {
        trayShowsAllProfiles(in: window) ? .allProfiles : .profile(currentProfileKey(in: window))
    }

    /// Makes the window's tray list the choice. Choosing another profile than the current one switches the window
    /// to it: its most recent tab is selected, one of the tray panel's mode first, or a new tab opens in it.
    func showInTray(_ choice: TotusTrayProfileChoice, tabManager: TabManager, preferringPrivate: Bool) {
        let window = tabManager.windowUUID
        switch choice {
        case .allProfiles:
            setTrayShowsAllProfiles(true, in: window)
        case .profile(let id):
            setTrayShowsAllProfiles(false, in: window)
            guard id != currentProfileKey(in: window), let profile = list.profile(withID: id) else { return }
            let profileTabs = tabManager.tabs.filter { listedProfileID(of: $0) == id }
            let panelTabs = profileTabs.filter { $0.isPrivate == preferringPrivate }
            if let tab = mostRecentTab(inTabs: panelTabs) ?? mostRecentTab(inTabs: profileTabs) {
                tabManager.selectTab(tab)
            } else {
                tabManager.totusOpenNewTab(inProfile: profile.tabProfileID, profiles: self)
            }
        }
    }
}

extension TabManager {
    /// The window's tabs of its current profile in the mode: those the toolbar counts, and that a swipe on the
    /// address bar or a keyboard shortcut moves among.
    func totusCurrentProfileTabs(isPrivate: Bool, profiles: TotusProfileManager = .shared) -> [Tab] {
        profiles.currentProfileTabs(isPrivate ? privateTabs : normalTabs, in: windowUUID)
    }

    /// Whether the tab belongs to the window's current profile, as the tabs it shows do.
    func totusIsInCurrentProfile(_ tab: Tab, profiles: TotusProfileManager = .shared) -> Bool {
        !profiles.currentProfileTabs([tab], in: windowUUID).isEmpty
    }

    /// The window's tabs of the mode that its tab tray lists.
    func totusTrayTabs(isPrivate: Bool, profiles: TotusProfileManager = .shared) -> [Tab] {
        profiles.trayTabs(isPrivate ? privateTabs : normalTabs, in: windowUUID)
    }

    /// Like `reorderTabs`, with indices among the tabs `visibleTabs` lists: the tab moves to the place of the tab
    /// it is dropped on, among all the tabs.
    func totusReorderTabs(isPrivate: Bool, fromIndex: Int, toIndex: Int, among visibleTabs: [Tab]) {
        let modeTabs = isPrivate ? privateTabs : normalTabs
        guard let indices = TotusTabOrder.indices(from: fromIndex, to: toIndex, of: visibleTabs, in: modeTabs) else {
            return
        }
        reorderTabs(isPrivate: isPrivate, fromIndex: indices.from, toIndex: indices.to)
    }
}

extension TabModel {
    func totusMarked(_ mark: TotusTabProfileMark?, imageScope: SiteImageScope) -> TabModel {
        var model = self
        model.totusProfileMark = mark
        model.totusImageScope = imageScope
        return model
    }
}
