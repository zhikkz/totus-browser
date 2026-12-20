// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
// TOTUS: the default profile's ID, for the closed tabs of each profile.
import Common
#endif
import Foundation
import Shared

open class ClosedTabsStore {
    private let prefs: Prefs
    private let maxNumberOfStoredClosedTabs = 10
    enum KeyedArchiverKeys: String {
        case recentlyClosedTabs
    }

    open lazy var tabs: [ClosedTab] = {
        guard let tabsData: Data = self.prefs.objectForKey(
            KeyedArchiverKeys.recentlyClosedTabs.rawValue
        ) as Any? as? Data,
              let unarchivedTabs = try? NSKeyedUnarchiver
            .unarchivedObject(ofClasses: [NSArray.self, ClosedTab.self], from: tabsData) as? [ClosedTab]
        else { return [] }

        return unarchivedTabs
    }()

    public init(prefs: Prefs) {
        self.prefs = prefs
    }

    open func addTab(_ url: URL, title: String?, lastExecutedTime: Timestamp?) {
#if TOTUS
        // TOTUS: a tab added without a profile is the default profile's.
        addTab(url, title: title, lastExecutedTime: lastExecutedTime, profileID: nil)
#else
        let recentlyClosedTab = ClosedTab(url: url, title: title, lastExecutedTime: lastExecutedTime)
        tabs.insert(recentlyClosedTab, at: 0)
        if tabs.count > maxNumberOfStoredClosedTabs {
            tabs.removeLast()
        }

        saveTabs(tabs)
#endif
    }

    open func popFirstTab() -> ClosedTab? {
        guard !tabs.isEmpty else { return nil }
        return tabs.removeFirst()
    }

    open func clearTabs() {
        prefs.removeObjectForKey(KeyedArchiverKeys.recentlyClosedTabs.rawValue)
        tabs = []
    }

    open func removeTabsFromDate(_ date: Date) {
        let timestampToRemoveFrom = date.toTimestamp()
        // If lastExecutedTime wasn't present on tab, we do not delete that tab since information isn't available
        tabs = tabs.filter { $0.lastExecutedTime ?? 0 < timestampToRemoveFrom }

        saveTabs(tabs)
    }

    private func saveTabs(_ tabs: [ClosedTab]) {
        let archivedTabsArray = try? NSKeyedArchiver.archivedData(withRootObject: tabs, requiringSecureCoding: true)
        prefs.setObject(archivedTabsArray, forKey: KeyedArchiverKeys.recentlyClosedTabs.rawValue)
    }
}

#if TOTUS
// TOTUS: each profile keeps its own most recently closed tabs. A record from before profiles, which has no
// profile, is the default profile's.
extension ClosedTabsStore {
    public func addTab(_ url: URL, title: String?, lastExecutedTime: Timestamp?, profileID: UUID?) {
        let key = Self.profileKey(profileID)
        let closedTab = ClosedTab(url: url,
                                  title: title,
                                  lastExecutedTime: lastExecutedTime,
                                  profileID: key == TotusProfileRoutes.defaultProfileID ? nil : key)
        tabs.insert(closedTab, at: 0)
        let ofProfile = tabs.indices.filter { Self.profileKey(tabs[$0].profileID) == key }
        if ofProfile.count > maxNumberOfStoredClosedTabs, let oldest = ofProfile.last {
            tabs.remove(at: oldest)
        }

        saveTabs(tabs)
    }

    public func tabs(forProfile profileID: UUID?) -> [ClosedTab] {
        let key = Self.profileKey(profileID)
        return tabs.filter { Self.profileKey($0.profileID) == key }
    }

    public func popFirstTab(forProfile profileID: UUID?) -> ClosedTab? {
        let key = Self.profileKey(profileID)
        guard let index = tabs.firstIndex(where: { Self.profileKey($0.profileID) == key }) else { return nil }
        let closedTab = tabs.remove(at: index)
        saveTabs(tabs)
        return closedTab
    }

    public func clearTabs(forProfile profileID: UUID?) {
        let key = Self.profileKey(profileID)
        tabs.removeAll { Self.profileKey($0.profileID) == key }
        saveTabs(tabs)
    }

    public func removeTabsFromDate(_ date: Date, forProfile profileID: UUID?) {
        let key = Self.profileKey(profileID)
        let timestampToRemoveFrom = date.toTimestamp()
        tabs.removeAll { Self.profileKey($0.profileID) == key && $0.lastExecutedTime ?? 0 >= timestampToRemoveFrom }
        saveTabs(tabs)
    }

    private static func profileKey(_ profileID: UUID?) -> UUID {
        profileID ?? TotusProfileRoutes.defaultProfileID
    }
}
#endif

open class ClosedTab: NSObject, NSSecureCoding {
    public static var supportsSecureCoding: Bool { return true }
    enum CodingKeys: String {
        case url, title, lastExecutedTime
#if TOTUS
        // TOTUS: the profile of the closed tab, absent for the default profile.
        case profileID
#endif
    }

    public let url: URL
    public let title: String?
    public let lastExecutedTime: Timestamp?
#if TOTUS
    // TOTUS: nil is the default profile.
    public let profileID: UUID?

    init(url: URL, title: String?, lastExecutedTime: Timestamp?, profileID: UUID? = nil) {
        self.title = title
        self.url = url
        self.lastExecutedTime = lastExecutedTime
        self.profileID = profileID
        super.init()
    }
#else
    init(url: URL, title: String?, lastExecutedTime: Timestamp?) {
        self.title = title
        self.url = url
        self.lastExecutedTime = lastExecutedTime
        super.init()
    }
#endif

    public required init?(coder: NSCoder) {
        guard let url = coder.decodeObject(of: [NSURL.self], forKey: CodingKeys.url.rawValue) as? URL,
              let title = coder.decodeObject(of: [NSString.self], forKey: CodingKeys.title.rawValue) as? String,
              let date = coder.decodeObject(forKey: CodingKeys.lastExecutedTime.rawValue) as? Timestamp
        else { return nil }

        self.title = title
        self.url = url
        self.lastExecutedTime = date
#if TOTUS
        // TOTUS: records from before profiles have none.
        self.profileID = coder.decodeObject(of: NSUUID.self, forKey: CodingKeys.profileID.rawValue).map { $0 as UUID }
#endif
        super.init()
    }

    open func encode(with coder: NSCoder) {
        coder.encode(url, forKey: CodingKeys.url.rawValue)
        coder.encode(title, forKey: CodingKeys.title.rawValue)
        coder.encode(lastExecutedTime, forKey: CodingKeys.lastExecutedTime.rawValue)
#if TOTUS
        // TOTUS: written only for tabs of profiles other than the default.
        if let profileID {
            coder.encode(profileID as NSUUID, forKey: CodingKeys.profileID.rawValue)
        }
#endif
    }
}
