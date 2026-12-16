// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Storage
import UIKit
import WebKit

/// The browser of a window, which shows what extensions present and their actions.
@MainActor
protocol TotusExtensionPresenting: AnyObject {
    /// Presents an extension's popup or a question it asks, over the page. false when nothing can be presented now.
    @discardableResult
    func totusPresentForExtension(_ controller: UIViewController) -> Bool
    /// The extensions' actions changed: the page button shows them again.
    func totusExtensionActionsDidChange()
}

enum TotusExtensionTabError: Error {
    case closed
    case notAllowed
    case noWindow
}

/// A tab as the extensions of its profile see it.
@MainActor
final class TotusExtensionTab: NSObject, WKWebExtensionTab {
    let tabUUID: TabUUID
    let profileID: UUID
    let isPrivate: Bool
    private(set) weak var tab: Tab?
    private weak var browser: TotusExtensionTabs?

    init(tab: Tab, browser: TotusExtensionTabs) {
        tabUUID = tab.tabUUID
        profileID = tab.totusProfileKey
        isPrivate = tab.isPrivate
        self.tab = tab
        self.browser = browser
    }

    /// Extensions may open web pages and their own pages, nothing that runs script in the page or leaves the app.
    static func allowsLoading(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "webkit-extension"].contains(scheme) || url.absoluteString == "about:blank"
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        browser?.window(of: self)
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        browser?.index(of: self) ?? NSNotFound
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        tab?.webView
    }

    func title(for context: WKWebExtensionContext) -> String? {
        tab?.title
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        tab?.url
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        !(tab?.isLoading ?? false)
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        browser?.isSelected(self) ?? false
    }

    /// A tap on the extension's action gives it the page, as `activeTab` asks.
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool {
        true
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        guard Self.allowsLoading(url) else { throw TotusExtensionTabError.notAllowed }
        guard let tab, tab.webView != nil else { throw TotusExtensionTabError.closed }
        tab.loadRequest(URLRequest(url: url))
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        guard let tab else { throw TotusExtensionTabError.closed }
        tab.reload(bypassCache: fromOrigin)
    }

    func goBack(for context: WKWebExtensionContext) async throws {
        guard let tab else { throw TotusExtensionTabError.closed }
        tab.goBack()
    }

    func goForward(for context: WKWebExtensionContext) async throws {
        guard let tab else { throw TotusExtensionTabError.closed }
        tab.goForward()
    }

    func activate(for context: WKWebExtensionContext) async throws {
        guard let browser, browser.select(self) else { throw TotusExtensionTabError.closed }
    }

    func close(for context: WKWebExtensionContext) async throws {
        guard let browser, browser.close(self) else { throw TotusExtensionTabError.closed }
    }
}

/// The tabs of one profile in a window of the app, normal or private.
@MainActor
final class TotusExtensionWindow: NSObject, WKWebExtensionWindow {
    struct Key: Hashable {
        let windowUUID: WindowUUID
        let profileID: UUID
        let isPrivate: Bool
    }

    let key: Key
    private weak var browser: TotusExtensionTabs?

    init(key: Key, browser: TotusExtensionTabs) {
        self.key = key
        self.browser = browser
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        browser?.tabs(in: key) ?? []
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        browser?.activeTab(in: key)
    }

    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType {
        .normal
    }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        .fullscreen
    }

    func isPrivate(for context: WKWebExtensionContext) -> Bool {
        key.isPrivate
    }

    func focus(for context: WKWebExtensionContext) async throws {}
}

/// What extensions see of the app: each profile's controller sees only that profile's tabs, and a window of the app
/// as two windows, one of its normal tabs and one of its private tabs, each there while it has tabs. The window in use
/// comes first. Controllers learn when their tabs open, close, become active and load.
@MainActor
final class TotusExtensionTabs: TabManagerDelegate, TabEventHandler {
    typealias TabManagers = @MainActor () -> [TabManager]
    typealias Controller = @MainActor (UUID) -> WKWebExtensionController?
    typealias ActiveWindow = @MainActor () -> WindowUUID?

    private final class WeakPresenter {
        weak var value: TotusExtensionPresenting?

        init(_ value: TotusExtensionPresenting) {
            self.value = value
        }
    }

    static let shared = TotusExtensionTabs()

    let tabEventWindowResponseType = TabEventHandlerWindowResponseType.allWindows
    private let tabManagers: TabManagers
    private let controller: Controller
    private let activeWindow: ActiveWindow
    private var tabAdapters: [TabUUID: TotusExtensionTab] = [:]
    private var windowAdapters: [TotusExtensionWindow.Key: TotusExtensionWindow] = [:]
    private var focusedWindows: [UUID: TotusExtensionWindow.Key] = [:]
    private var presenters: [WindowUUID: WeakPresenter] = [:]
    private var observedWindows: Set<WindowUUID> = []

    init(tabManagers: @escaping TabManagers = TotusExtensionTabs.allTabManagers,
         controller: @escaping Controller = { TotusExtensionRuntime.shared.runningController(ofProfile: $0) },
         activeWindow: @escaping ActiveWindow = { TotusProfileManager.shared.activeWindow }) {
        self.tabManagers = tabManagers
        self.controller = controller
        self.activeWindow = activeWindow
        register(self, forTabEvents: .didChangeURL, .didLoadPageMetadata)
    }

    static func allTabManagers() -> [TabManager] {
        let windowManager: WindowManager = AppContainer.shared.resolve()
        return windowManager.allWindowTabManagers()
    }

    /// Follows the window's tabs, and shows extensions' popups and questions in its browser.
    func observe(_ tabManager: TabManager, presenter: TotusExtensionPresenting) {
        presenters[tabManager.windowUUID] = WeakPresenter(presenter)
        guard observedWindows.insert(tabManager.windowUUID).inserted else { return }
        tabManager.addDelegate(self)
    }

    // MARK: - What extensions see

    func windows(ofProfile profileID: UUID) -> [TotusExtensionWindow] {
        orderedTabManagers().flatMap { tabManager in
            [false, true].compactMap { isPrivate in
                let key = TotusExtensionWindow.Key(windowUUID: tabManager.windowUUID,
                                                   profileID: profileID,
                                                   isPrivate: isPrivate)
                return tabManager.tabs.contains(where: { matches($0, key) }) ? windowAdapter(for: key) : nil
            }
        }
    }

    /// The window in use, while its selected tab is one of the profile's.
    func focusedWindow(ofProfile profileID: UUID) -> TotusExtensionWindow? {
        guard let tabManager = orderedTabManagers().first,
              let selected = tabManager.selectedTab,
              selected.totusProfileKey == profileID else { return nil }
        return windowAdapter(for: key(of: selected))
    }

    func adapter(for tab: Tab) -> TotusExtensionTab {
        if let adapter = tabAdapters[tab.tabUUID], adapter.tab === tab, adapter.profileID == tab.totusProfileKey {
            return adapter
        }
        let adapter = TotusExtensionTab(tab: tab, browser: self)
        tabAdapters[tab.tabUUID] = adapter
        return adapter
    }

    func tabs(in key: TotusExtensionWindow.Key) -> [TotusExtensionTab] {
        tabManager(of: key.windowUUID)?.tabs.filter { matches($0, key) }.map(adapter(for:)) ?? []
    }

    func activeTab(in key: TotusExtensionWindow.Key) -> TotusExtensionTab? {
        guard let selected = tabManager(of: key.windowUUID)?.selectedTab, matches(selected, key) else { return nil }
        return adapter(for: selected)
    }

    func window(of adapter: TotusExtensionTab) -> TotusExtensionWindow? {
        guard let tab = adapter.tab else { return nil }
        return windowAdapter(for: key(of: tab))
    }

    func index(of adapter: TotusExtensionTab) -> Int? {
        guard let tab = adapter.tab else { return nil }
        return tabs(in: key(of: tab)).firstIndex { $0 === adapter }
    }

    func isSelected(_ adapter: TotusExtensionTab) -> Bool {
        guard let tab = adapter.tab else { return false }
        return tabManager(of: tab.windowUUID)?.selectedTab === tab
    }

    @discardableResult
    func select(_ adapter: TotusExtensionTab) -> Bool {
        guard let tab = adapter.tab, let tabManager = tabManager(of: tab.windowUUID) else { return false }
        tabManager.selectTab(tab, previous: nil, immediatePreservation: false)
        return true
    }

    @discardableResult
    func close(_ adapter: TotusExtensionTab) -> Bool {
        guard let tab = adapter.tab, let tabManager = tabManager(of: tab.windowUUID) else { return false }
        tabManager.removeTab(tab.tabUUID)
        return true
    }

    /// Opens a tab for an extension of the profile, in the window asked for or the one in use, private only when the
    /// extension runs in private tabs. The new tab joins the profile: it opens after one of the profile's tabs.
    func openTab(ofProfile profileID: UUID,
                 url: URL?,
                 in window: TotusExtensionWindow?,
                 after parent: TotusExtensionTab?,
                 selects: Bool,
                 allowsPrivate: Bool) throws -> TotusExtensionTab {
        if let url, !TotusExtensionTab.allowsLoading(url) { throw TotusExtensionTabError.notAllowed }
        let candidates = [window, focusedWindow(ofProfile: profileID)].compactMap { $0 } + windows(ofProfile: profileID)
        guard let key = candidates.map(\.key).first(where: { allowsPrivate || !$0.isPrivate }),
              let tabManager = tabManager(of: key.windowUUID) else { throw TotusExtensionTabError.noWindow }
        let anchor = parent?.tab.flatMap { matches($0, key) ? $0 : nil }
            ?? tabManager.selectedTab.flatMap { matches($0, key) ? $0 : nil }
            ?? tabManager.tabs.last { matches($0, key) }
        guard let anchor else { throw TotusExtensionTabError.noWindow }
        let tab = tabManager.addTab(url.map { URLRequest(url: $0) },
                                    afterTab: anchor,
                                    zombie: false,
                                    isPrivate: key.isPrivate,
                                    groupID: nil)
        if selects {
            tabManager.selectTab(tab, previous: nil, immediatePreservation: false)
        }
        return adapter(for: tab)
    }

    /// The browser of the tab's window, or of the window in use.
    func presenter(for adapter: TotusExtensionTab?) -> TotusExtensionPresenting? {
        let window = adapter?.tab?.windowUUID ?? orderedTabManagers().first?.windowUUID
        return window.flatMap { presenters[$0]?.value }
    }

    func actionsDidChange() {
        presenters.values.forEach { $0.value?.totusExtensionActionsDidChange() }
    }

    // MARK: - TabManagerDelegate

    func tabManager(_ tabManager: TabManager, didAddTab tab: Tab, placeNextToParentTab: Bool, isRestoring: Bool) {
        guard let controller = controller(tab.totusProfileKey) else { return }
        controller.didOpenTab(adapter(for: tab))
    }

    func tabManager(_ tabManager: TabManager, didRemoveTab tab: Tab, isRestoring: Bool) {
        guard let adapter = tabAdapters.removeValue(forKey: tab.tabUUID) else { return }
        controller(adapter.profileID)?.didCloseTab(adapter, windowIsClosing: false)
    }

    func tabManager(_ tabManager: TabManager, didSelectedTabChange selectedTab: Tab, previousTab: Tab?, isRestoring: Bool) {
        let profileID = selectedTab.totusProfileKey
        guard let controller = controller(profileID) else { return }
        let windowKey = key(of: selectedTab)
        if focusedWindows[profileID] != windowKey {
            focusedWindows[profileID] = windowKey
            controller.didFocusWindow(windowAdapter(for: windowKey))
        }
        let previous = previousTab.flatMap { $0.totusProfileKey == profileID ? adapter(for: $0) : nil }
        controller.didActivateTab(adapter(for: selectedTab), previousActiveTab: previous)
    }

    // MARK: - TabEventHandler

    func tab(_ tab: Tab, didChangeURL url: URL) {
        changed([.URL, .title, .loading], of: tab)
    }

    func tab(_ tab: Tab, didLoadPageMetadata metadata: PageMetadata) {
        changed([.title, .loading], of: tab)
    }

    private func changed(_ properties: WKWebExtension.TabChangedProperties, of tab: Tab) {
        guard let adapter = tabAdapters[tab.tabUUID], adapter.tab === tab else { return }
        controller(adapter.profileID)?.didChangeTabProperties(properties, for: adapter)
    }

    // MARK: - Windows

    private func orderedTabManagers() -> [TabManager] {
        let all = tabManagers()
        guard let active = activeWindow(), let index = all.firstIndex(where: { $0.windowUUID == active }) else {
            return all
        }
        var ordered = all
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    private func tabManager(of window: WindowUUID) -> TabManager? {
        tabManagers().first { $0.windowUUID == window }
    }

    private func key(of tab: Tab) -> TotusExtensionWindow.Key {
        TotusExtensionWindow.Key(windowUUID: tab.windowUUID, profileID: tab.totusProfileKey, isPrivate: tab.isPrivate)
    }

    private func matches(_ tab: Tab, _ key: TotusExtensionWindow.Key) -> Bool {
        tab.totusProfileKey == key.profileID && tab.isPrivate == key.isPrivate
    }

    private func windowAdapter(for key: TotusExtensionWindow.Key) -> TotusExtensionWindow {
        if let window = windowAdapters[key] { return window }
        let window = TotusExtensionWindow(key: key, browser: self)
        windowAdapters[key] = window
        return window
    }
}
