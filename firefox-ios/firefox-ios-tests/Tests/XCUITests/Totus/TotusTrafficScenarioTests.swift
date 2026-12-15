// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import XCTest

/// Drives the app through the scenarios CI records network traffic for. CI passes the app's URL scheme in
/// `TOTUS_URL_SCHEME`; without it the tests are skipped. Each scenario prints `TOTUS-PHASE <epoch> <name>` when
/// it starts, so the capture can tell which one a connection belongs to. XCTest runs them in name order.
@MainActor
final class TotusTrafficScenarioTests: XCTestCase {
    private static let pages = ["https://example.com/", "https://www.wikipedia.org/"]
    private static let article = "https://en.wikipedia.org/wiki/Web_browser"
    /// Rows that leave Settings (web pages, the App Store, the iOS Settings app, onboarding), copy text, or ask
    /// for the device passcode. The walk does not open them.
    private static let skippedRows: Set<String> = [
        "DefaultBrowserSettings",
        AccessibilityIdentifiers.Settings.ShowIntroduction.title,
        AccessibilityIdentifiers.Settings.Help.title,
        AccessibilityIdentifiers.Settings.SendFeedback.title,
        AccessibilityIdentifiers.Settings.RateOnAppStore.title,
        AccessibilityIdentifiers.Settings.YourRights.title,
        AccessibilityIdentifiers.Settings.PrivacyPolicy.title,
        AccessibilityIdentifiers.Settings.Version.title,
        AccessibilityIdentifiers.Settings.Logins.title,
    ]
    /// Pages whose rows act outside Settings (changing the app icon shows a system alert, a Siri shortcut opens
    /// iOS's Add to Siri sheet); the walk opens them but not their rows.
    private static let leafPages: Set<String> = [
        AccessibilityIdentifiers.Settings.AppIconSelection.settingsRowTitle,
        AccessibilityIdentifiers.Settings.Licenses.title,
        "SiriSettings",
        // Its rows open an editor sheet or a new tab; test8Profiles uses them.
        "TotusProfiles.Setting",
    ]
    /// Rows whose page opens only after the device passcode.
    private static let authenticatedRows: Set<String> = [
        AccessibilityIdentifiers.Settings.CreditCard.title,
    ]
    private static let settingsBudget: TimeInterval = 18 * 60
    /// The title `TotusTestBookmarksLaunch` gives the bookmark of `LaunchArguments.TotusTestBookmarkProfiles`.
    private static let testBookmark = "Totus Test Bookmark"
    /// Whether an earlier attempt of test9Proxy stopped the proxy, which a retry cannot start again.
    private static var proxyStopped = false

    private var scheme = ""
    /// Whether the walk printed the screen when it first could not reach a row.
    private var describedScreen = false

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = true
        guard let scheme = ProcessInfo.processInfo.environment["TOTUS_URL_SCHEME"], !scheme.isEmpty else {
            throw XCTSkip("TOTUS_URL_SCHEME is not set")
        }
        self.scheme = scheme
        addUIInterruptionMonitor(withDescription: "System alert") { (alert) -> Bool in
            guard let button = Self.button(in: alert, titled: ["Don’t Allow", "Don't Allow", "Cancel", "OK"]) else {
                return false
            }
            print("Dismissed the system alert \(alert.label)")
            button.tap()
            return true
        }
    }

    override func tearDown() async throws {
        try await super.tearDown()
    }

    func test1BrowsePublicPages() throws {
        let app = Self.makeApp()
        Self.mark("browsing")
        // Started by the link itself, the app twice did not answer the first query in time; the scenarios that
        // launch it first never had this.
        app.launch()
        for page in Self.pages {
            let link = try Self.openURL(scheme: scheme, page: page)
            // Hands the link to the app directly, without the confirmation iOS shows for `simctl openurl`.
            app.open(link)
            XCTAssertTrue(app.webViews.links.firstMatch.waitForExistence(timeout: 60), "\(page) showed no link")
            // Gives the page's later requests, and anything the app sends after a page load, time to go out.
            Self.idle(15, "on \(page)")
        }
    }

    func test2BackgroundAndForeground() {
        let app = Self.makeApp()
        app.launch()
        Self.idle(10, "after launch")
        Self.mark("background")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackgroundSuspended, timeout: 30) || app.state == .runningBackground)
        Self.idle(30, "in the background")
        Self.mark("foreground")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        Self.idle(20, "back in the foreground")
    }

    func test3SettingsPages() {
        executionTimeAllowance = Self.settingsBudget + 7 * 60
        let app = Self.makeApp()
        app.launch()
        Self.mark("settings")
        let deadline = Date().addingTimeInterval(Self.settingsBudget)
        guard openSettings(app) else { return }
        let rows = rowKeys(app)
        XCTAssertFalse(rows.isEmpty, "Settings shows no rows")
        var visited: [String] = []
        for row in rows where Date() < deadline && openFromRoot(row, top: rows.first, in: app) {
            Self.mark("settings/\(row)")
            unlockIfAsked()
            visited.append(row)
            Self.idle(3, row)
            guard returnToRoot(app) else { break }
        }
        // The payment methods page, which the walk must reach, goes first.
        let settings = AccessibilityIdentifiers.Settings.self
        let autofill = settings.AutofillsPasswords.title
        let walkOrder = rows.filter { $0 == autofill } + rows.filter { $0 != autofill }
        for row in walkOrder
        where !Self.leafPages.contains(row) && Date() < deadline && openFromRoot(row, top: rows.first, in: app) {
            Self.mark("settings/\(row)")
            visited += walkChildren(of: row, top: rows.first, in: app, deadline: deadline)
            guard returnToRoot(app) else { break }
        }
        print("Settings walk opened \(visited.count) pages: \(visited.joined(separator: ", "))")
        let paymentMethods = "\(autofill)/\(settings.CreditCard.title)"
        XCTAssertTrue(visited.contains(paymentMethods), "The walk did not open the payment methods page")
        if Date() >= deadline {
            print("Settings walk stopped at its \(Int(Self.settingsBudget)) s budget")
        }
        let done = SettingsSelectors().DONE_BUTTON.element(in: app)
        if done.waitForExistence(timeout: 5) { done.tap() }
    }

    func test4NewPrivateTab() {
        let app = Self.makeApp()
        app.launch()
        Self.mark("private tab")
        ToolbarScreen(app: app).tapOnTabsButton()
        let tabTray = TabTrayScreen(app: app)
        tabTray.switchToPrivateMode()
        tabTray.tapOnNewTabButton()
        Self.idle(20, "on a new private tab")
    }

    /// Opens every page of the developer tools panel on a public page, runs code, loads the original HTML and
    /// shows Eruda, which must not load anything from elsewhere.
    func test5DeveloperTools() throws {
        let app = Self.makeApp()
        Self.mark("developer tools")
        app.open(try Self.openURL(scheme: scheme, page: Self.pages[0]))
        XCTAssertTrue(app.webViews.links.firstMatch.waitForExistence(timeout: 60), "\(Self.pages[0]) showed no link")
        ToolbarScreen(app: app).tapSettingsMenuButton()
        let menuItem = app.cells["MainMenu.TotusDeveloperTools"]
        guard menuItem.waitForExistence(timeout: 10) else {
            XCTFail("The main menu has no Developer Tools item")
            return
        }
        menuItem.tap()
        for page in ["Response", "Source", "Cookies", "Storage", "Console"] {
            let row = element("TotusDevTools.\(page)", in: app)
            guard row.waitForExistence(timeout: 10) else {
                XCTFail("The panel has no \(page) row")
                continue
            }
            Self.mark("developer tools/\(page)")
            row.tap()
            Self.idle(3, page)
            if page == "Source", app.segmentedControls.buttons.count > 1 {
                app.segmentedControls.buttons.element(boundBy: 1).tap()
                let load = element("TotusDevTools.LoadOriginal", in: app)
                if load.waitForExistence(timeout: 5) {
                    load.tap()
                    Self.idle(5, "the original HTML")
                }
            }
            if page == "Console" {
                let code = app.textViews["TotusDevTools.Code"]
                if code.waitForExistence(timeout: 5) {
                    code.tap()
                    // A result worked out on the page, so the check does not depend on the site's wording.
                    code.typeText("[\"totus\", 6 * 7].join(\"-\")")
                    element("TotusDevTools.Run", in: app).tap()
                    XCTAssertTrue(app.staticTexts["totus-42"].waitForExistence(timeout: 10), "Code did not run")
                }
            }
            goBack(app)
        }
        Self.mark("developer tools/eruda")
        let show = element("TotusDevTools.ShowEruda", in: app)
        XCTAssertTrue(show.waitForExistence(timeout: 10), "The panel has no button that shows Eruda")
        show.tap()
        XCTAssertTrue(app.webViews.staticTexts["Console"].waitForExistence(timeout: 20), "Eruda did not open")
        Self.idle(15, "with Eruda open")
    }

    /// Summarizes an article with Apple's on-device model, the only summarizer Totus keeps. While the summary is made
    /// (`summarize/summary`), CI lets the app and its web views reach nothing but the article's site. Skipped where
    /// Apple Intelligence is not available, since the app then offers no Summarize item.
    func test6Summarize() throws {
        let app = Self.makeApp()
        Self.mark("summarize")
        app.open(try Self.openURL(scheme: scheme, page: Self.article))
        XCTAssertTrue(app.webViews.links.firstMatch.waitForExistence(timeout: 60), "\(Self.article) showed no link")
        Self.idle(15, "on the article")
        ToolbarScreen(app: app).tapSettingsMenuButton()
        let menuItem = app.cells[AccessibilityIdentifiers.MainMenu.summarizePage]
        guard menuItem.waitForExistence(timeout: 30) else {
            print("Summarize: the main menu has no Summarize item")
            throw XCTSkip("The main menu has no Summarize item: Apple Intelligence is not available")
        }
        Self.mark("summarize/summary")
        menuItem.tap()
        let allow = element(AccessibilityIdentifiers.Summarizer.tosAllowButton, in: app)
        if allow.waitForExistence(timeout: 10) {
            allow.tap()
        }
        let summary = element(AccessibilityIdentifiers.Summarizer.summaryTableView, in: app)
        let error = element(AccessibilityIdentifiers.Summarizer.errorContentView, in: app)
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline && !Self.isShown(summary) && !Self.isShown(error) {
            Self.idle(2, "summarizing")
        }
        if Self.isShown(error) {
            let texts = error.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
            print("Summarize: showed an error: \(texts.joined(separator: " | "))")
            Self.idle(10, "with the error open")
            // Simulators on CI report the model as available, but it cannot run there. The capture of this phase
            // still covers everything the app sends for Summarize; the summary itself is checked on a device.
            throw XCTSkip("Apple's on-device model could not summarize here: \(texts.joined(separator: " | "))")
        }
        let outcome = Self.isShown(summary) ? "a summary" : "nothing"
        print("Summarize: showed \(outcome)")
        XCTAssertTrue(Self.isShown(summary), "Summarize showed \(outcome)")
        Self.idle(10, "with the summary open")
    }

    /// Loads a local page that requests images from trackers on the Disconnect lists Totus bundles, and from one
    /// ordinary site. CI fails if any process looks up or reaches a tracker. The page comes from CI's own server,
    /// named in `TOTUS_PAGE_SERVER`; without it the test is skipped.
    func test7TrackerBlocking() throws {
        guard let server = ProcessInfo.processInfo.environment["TOTUS_PAGE_SERVER"], !server.isEmpty else {
            throw XCTSkip("TOTUS_PAGE_SERVER is not set")
        }
        let app = Self.makeApp()
        Self.mark("trackers")
        app.open(try Self.openURL(scheme: scheme, page: "\(server)/trackers.html"))
        let finished = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Finished:'"))
            .firstMatch
        guard finished.waitForExistence(timeout: 90) else {
            XCTFail("The tracker page did not finish")
            return
        }
        print("Trackers: \(finished.label)")
        let items = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS '): '"))
        for item in items.allElementsBoundByIndex {
            print("Trackers: \(item.label)")
        }
        XCTAssertTrue(finished.label.contains("control loaded"), finished.label)
        XCTAssertTrue(finished.label.contains(", 0 of "), finished.label)
        Self.idle(10, "on the tracker page")
    }

    /// Opens a page, then starts with a profile list that cannot be read: the app says so, still cannot read it when
    /// asked to try again, and loads nothing until the list is reset, which opens the page again. CI checks the app
    /// sent nothing in the `profile-list` phases.
    func test8ProfileListDamaged() throws {
        addTeardownBlock { @MainActor [self] in
            guard testRun?.hasSucceeded == false else { return }
            Self.resetUnreadableProfileList()
        }
        let app = Self.makeApp()
        app.launch()
        Self.mark("profile-list-setup")
        app.open(try Self.openURL(scheme: scheme, page: Self.pages[0]))
        XCTAssertTrue(app.webViews.links.firstMatch.waitForExistence(timeout: 60), "\(Self.pages[0]) showed no link")
        Self.idle(10, "on \(Self.pages[0])")
        // The app saves its tabs when it goes to the background; UI tests restore them only with EnableSessionRestore.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackgroundSuspended, timeout: 30) || app.state == .runningBackground)
        Self.idle(5, "while the tabs are saved")
        app.terminate()
        Self.idle(5, "after closing the app")

        Self.mark("profile-list/blocked")
        app.launchArguments += [LaunchArguments.EnableSessionRestore, LaunchArguments.TotusTestDamagedProfileList]
        app.launch()
        // A button of an alert can match twice in the accessibility tree.
        let retry = app.buttons["TotusProfileList.Retry"].firstMatch
        guard retry.waitForExistence(timeout: 30) else {
            XCTFail("The app did not say the profile list cannot be read")
            return
        }
        Self.idle(15, "while the profile list blocks every page")
        Self.printProfileListScreen(app, "while the list blocks every page")

        Self.mark("profile-list/retry")
        retry.tap()
        Self.idle(3, "trying the profile list again")
        XCTAssertTrue(retry.waitForExistence(timeout: 10), "Trying again did not say the list still cannot be read")
        app.buttons["TotusProfileList.Reset"].firstMatch.tap()
        let confirm = app.buttons["TotusProfileList.ResetConfirm"].firstMatch
        guard confirm.waitForExistence(timeout: 10) else {
            XCTFail("Resetting did not ask first")
            return
        }

        Self.mark("profile-list-reset")
        confirm.tap()
        let tryAgain = app.webViews.buttons[String.ErrorPageTryAgain]
        let link = app.webViews.links.firstMatch
        let start = Date()
        while (tryAgain.exists || !link.exists) && Date().timeIntervalSince(start) < 60 {
            Self.idle(1, "until the page opens again")
        }
        let shown = app.webViews.staticTexts.allElementsBoundByIndex.prefix(10).map(\.label)
        if !link.exists || tryAgain.exists {
            Self.printProfileListScreen(app, "after resetting")
        }
        XCTAssertTrue(link.exists && !tryAgain.exists, "Resetting did not open the page again; the web views show \(shown)")
        XCTAssertFalse(retry.exists, "The app still says the profile list cannot be read")
        Self.idle(5, "on the page after resetting")
        app.terminate()
    }

    /// Adds a profile in Settings and opens a new tab in it, which closes Settings.
    func test8Profiles() {
        let app = Self.makeApp()
        app.launch()
        Self.mark("profiles")
        guard openSettings(app), open("TotusProfiles.Setting", in: app) else { return }
        let add = app.buttons["TotusProfiles.Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The profiles page did not open")
        add.tap()
        let name = app.textFields["TotusProfiles.Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "The profile editor did not open")
        name.tap()
        name.typeText("Work")
        app.buttons["TotusProfiles.Save"].tap()
        let openTab = element("TotusProfiles.OpenNewTab.Work", in: app)
        XCTAssertTrue(openTab.waitForExistence(timeout: 10), "The new profile is not listed")
        openTab.tap()
        XCTAssertTrue(settingsRoot(app).waitForNonExistence(timeout: 10), "Opening a tab did not close Settings")
        Self.idle(5, "in a new tab of the new profile")
        app.terminate()
    }

    /// Opens the homepage and the bookmarks panel in a profile that shares the default profile's bookmarks, then in
    /// one with its own. No profile has visited the bookmark's host, so neither may fetch its icon: CI checks the app
    /// sent nothing in the `bookmarks` phases and never looked the host up.
    func test8ProfilesBookmarks() {
        let app = Self.makeApp()
        app.launchArguments.append(LaunchArguments.TotusTestBookmarkProfiles)
        app.launch()
        guard openSettings(app), open("TotusProfiles.Setting", in: app) else { return }
        let shared = element("TotusProfiles.OpenNewTab.Shared", in: app)
        XCTAssertTrue(shared.waitForExistence(timeout: 10), "The test profiles are not listed")
        Self.mark("bookmarks/shared-homepage")
        shared.tap()
        XCTAssertTrue(settingsRoot(app).waitForNonExistence(timeout: 10), "Opening a tab did not close Settings")
        XCTAssertTrue(homepageBookmark(app).waitForExistence(timeout: 10),
                      "The homepage of the sharing profile does not show the default profile's bookmark")
        Self.idle(10, "on the homepage of a profile sharing the bookmarks")

        Self.mark("bookmarks/shared-panel")
        openBookmarksPanel(app, library: "Bookmarks shared with the default profile")
        XCTAssertTrue(panelBookmark(app).waitForExistence(timeout: 10),
                      "The sharing profile does not list the default profile's bookmark")
        Self.idle(10, "on the bookmarks of a profile sharing them")
        closeLibrary(app)

        Self.mark("bookmarks-settings")
        guard openSettings(app), open("TotusProfiles.Setting", in: app) else { return }
        let separate = element("TotusProfiles.OpenNewTab.Separate", in: app)
        XCTAssertTrue(separate.waitForExistence(timeout: 10), "The test profiles are not listed")
        Self.mark("bookmarks/separate-panel")
        separate.tap()
        XCTAssertTrue(settingsRoot(app).waitForNonExistence(timeout: 10), "Opening a tab did not close Settings")
        XCTAssertTrue(homepageBookmark(app).waitForNonExistence(timeout: 10),
                      "The homepage of a profile with its own bookmarks shows the default profile's")
        openBookmarksPanel(app, library: "This profile’s own bookmarks")
        XCTAssertFalse(panelBookmark(app).waitForExistence(timeout: 5),
                       "A profile with its own bookmarks lists the default profile's")
        Self.idle(5, "on the bookmarks of a profile with its own")
        app.terminate()
        Self.mark("bookmarks-done")
    }

    /// The test bookmark in the homepage's bookmarks section, which the test launch turns on.
    private func homepageBookmark(_ app: XCUIApplication) -> XCUIElement {
        app.cells.matching(identifier: AccessibilityIdentifiers.FirefoxHomepage.Bookmarks.itemCell)
            .matching(NSPredicate(format: "label == %@", Self.testBookmark)).firstMatch
    }

    /// The test bookmark in the bookmarks panel, not in the homepage under it.
    private func panelBookmark(_ app: XCUIApplication) -> XCUIElement {
        app.tables[AccessibilityIdentifiers.LibraryPanels.BookmarksPanel.tableView].cells.staticTexts[Self.testBookmark]
    }

    /// Opens the bookmarks panel from the menu, as a person does, and checks the library it says it shows. When it
    /// is another, prints the profile the tab tray says the window uses.
    private func openBookmarksPanel(_ app: XCUIApplication, library: String) {
        let menu = app.buttons[AccessibilityIdentifiers.Toolbar.settingsMenuButton]
        if !menu.waitForExistence(timeout: 10) {
            print("Bookmarks: no menu button; \(walkState(of: homepageBookmark(app), in: app)), "
                  + "\(app.keyboards.count) keyboards, library \(element("TotusBookmarks.Library", in: app).exists)")
        }
        ToolbarScreen(app: app).tapSettingsMenuButton()
        MainMenuScreen(app: app).tapBookmarks()
        let banner = element("TotusBookmarks.Library", in: app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "The bookmarks panel does not say which library it shows")
        XCTAssertEqual(banner.label, library)
        guard banner.label != library else { return }
        closeLibrary(app)
        print("Bookmarks: the panel showed \"\(banner.label)\"; the tab tray shows \(trayProfile(app))")
        ToolbarScreen(app: app).tapSettingsMenuButton()
        MainMenuScreen(app: app).tapBookmarks()
    }

    /// The label of the tab tray's profile picker: the profile it says the window uses.
    private func trayProfile(_ app: XCUIApplication) -> String {
        ToolbarScreen(app: app).tapOnTabsButton()
        let picker = app.buttons["TotusTabTrayProfileButton"]
        let label = picker.waitForExistence(timeout: 10) ? "\"\(picker.label)\"" : "no profile picker"
        let done = app.buttons[AccessibilityIdentifiers.TabTray.doneButton]
        if done.waitForExistence(timeout: 5) {
            done.tap()
        }
        return label
    }

    private func closeLibrary(_ app: XCUIApplication) {
        let done = app.buttons[AccessibilityIdentifiers.LibraryPanels.topRightButton]
        if done.waitForExistence(timeout: 5) {
            done.tap()
        } else {
            app.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(app.tables[AccessibilityIdentifiers.LibraryPanels.BookmarksPanel.tableView]
            .waitForNonExistence(timeout: 10), "The library did not close")
    }

    /// Opens the target through an HTTP proxy, then through a SOCKS5 proxy with a password, makes the requests the
    /// app makes for a tab, checks a page has no WebRTC or WebTransport with the proxy on, not even in frames no user
    /// script runs in or in a worker, asks a host that offers HTTP/3 for pages, and stops the proxy: the next page
    /// must not load. The proxy runs on loopback, so CI checks the app sent nothing the capture sees (no UDP at all),
    /// never looked the target up and never reached the page's STUN server.
    func test9Proxy() throws {
        executionTimeAllowance = 20 * 60
        let environment = ProcessInfo.processInfo.environment
        guard let http = environment["TOTUS_HTTP_PROXY"], !http.isEmpty,
              let socks = environment["TOTUS_SOCKS_PROXY"], !socks.isEmpty,
              let target = environment["TOTUS_PROXY_TARGET"], !target.isEmpty else {
            throw XCTSkip("TOTUS_HTTP_PROXY, TOTUS_SOCKS_PROXY and TOTUS_PROXY_TARGET are not set")
        }
        guard !Self.proxyStopped else {
            throw XCTSkip("An earlier attempt stopped the test proxy")
        }
        // The query only keeps each phase's page apart in WebKit's cache: the address bar shows the host alone.
        let page = "https://\(target)/"
        // The app from the previous scenario must not send anything once the proxy phases start.
        XCUIApplication().terminate()
        Self.idle(3, "after the previous scenario")

        var app = Self.makeApp(proxy: http)
        Self.mark("proxy/http")
        app.launch()
        app.open(try Self.openURL(scheme: scheme, page: page + "?through=http"))
        XCTAssertTrue(Self.waitForLoad(app, host: target, timeout: 180, "the page through the HTTP proxy"),
                      "The page did not load through the HTTP proxy")
        Self.idle(10, "on the page through the HTTP proxy")
        app.terminate()

        app = Self.makeApp(proxy: socks)
        // XCUITest takes about two minutes to read the screen while a link preview's web view is up, which on a
        // slow runner runs past its limit. The preview's web view has the tab's configuration, and so its proxy.
        app.launchArguments.append(LaunchArguments.TotusTestNoLinkPreviews)
        Self.mark("proxy/socks")
        app.launch()
        app.open(try Self.openURL(scheme: scheme, page: page + "?through=socks"))
        let socksLoaded = Self.waitForLoad(app, host: target, timeout: 180, "the page through the SOCKS5 proxy")
        XCTAssertTrue(socksLoaded, "The page did not load through the SOCKS5 proxy")
        Self.idle(10, "on the page through the SOCKS5 proxy")
        if socksLoaded {
            try makeTabRequests(app, target: target)
        }

        Self.mark("proxy/webrtc")
        app.open(try Self.openURL(scheme: scheme, page: "http://webrtc.totus.test/"))
        let finished = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Finished:'"))
            .firstMatch
        if finished.waitForExistence(timeout: 120) {
            let lines = ["Available:", "Interfaces:", "WebTransport:"].map { prefix in
                app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch.label
            }
            lines.forEach { print("WebRTC: \($0)") }
            print("WebRTC: \(finished.label)")
            let candidates = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Candidate:'"))
            for candidate in candidates.allElementsBoundByIndex {
                print("WebRTC: \(candidate.label)")
            }
            let expected = ["Available: page false, blank frame false, source frame false, markup frame false, "
                            + "nested frame false",
                            "Interfaces: none",
                            "WebTransport: page false, frames false, worker false, attempt unavailable"]
            XCTAssertEqual(lines, expected, "A page of a profile with a proxy has WebRTC or WebTransport")
            XCTAssertEqual(candidates.count, 0, "A page of a profile with a proxy got WebRTC candidates")
        } else {
            XCTFail("The WebRTC page did not finish")
        }

        // The host offers HTTP/3. Through the proxy every response must come over TCP; CI's capture shows whether
        // the app sent any UDP (QUIC) around it.
        Self.mark("proxy/http3")
        app.open(try Self.openURL(scheme: scheme, page: "http://http3.totus.test/"))
        let answered = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Finished:'"))
            .firstMatch
        if answered.waitForExistence(timeout: 120) {
            let protocols = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Protocols:'"))
                .firstMatch.label
            print("HTTP3: \(protocols)")
            print("HTTP3: \(answered.label)")
            XCTAssertFalse(protocols.split(separator: " ").contains("h3"), "A response came over HTTP/3: \(protocols)")
        } else {
            XCTFail("The HTTP/3 page did not finish")
        }

        Self.mark("proxy/self-check")
        checkSelfCheckPage(app)

        Self.mark("proxy/language")
        app = try checkLanguages(app, proxy: socks)

        Self.mark("proxy/stopped")
        let stopped = "Totus test proxy stopped"
        Self.proxyStopped = true
        app.open(try Self.openURL(scheme: scheme, page: "http://control.totus.test/stop"))
        XCTAssertTrue(Self.waitForPage(app, text: stopped, timeout: 120, "the control page"),
                      "The proxy's control page did not load")
        Self.idle(3, "while the proxy stops")
        app.open(try Self.openURL(scheme: scheme, page: page + "?through=nothing"))
        let loadedWithoutProxy = Self.waitForLoad(app,
                                                  host: target,
                                                  replacing: stopped,
                                                  timeout: 90,
                                                  "the page without the proxy")
        XCTAssertFalse(loadedWithoutProxy, "The page loaded without the proxy")
        Self.idle(10, "after the proxy stopped")
        app.terminate()
    }

    /// The requests the app makes for a tab, through the SOCKS5 proxy: the certificate of the target's page, then, on
    /// the page test_proxy.py serves at requests.totus.test, copying and saving its image, downloading its file,
    /// opening its Wallet pass and loading its original HTML in the developer tools. CI checks in the proxy's log, with
    /// tab_requests.py, that each one reached the proxy with the tab's cookies and that the cookies set in reply went
    /// back to the tab.
    private func makeTabRequests(_ app: XCUIApplication, target: String) throws {
        Self.mark("proxy/certificate")
        ToolbarScreen(app: app).tapSettingsMenuButton()
        MainMenuScreen(app: app).tapSiteProtections()
        let protections = TrackingProtectionScreen(app: app)
        protections.tapConnectionSecurityStatus()
        protections.tapViewCertificate()
        let subjectName = TrackingProtectionSelectors()
            .certificateSection(named: .Menu.EnhancedTrackingProtection.certificateSubjectName)
            .element(in: app)
        let certificateLoaded = subjectName.waitForExistence(timeout: 60)
        print("Proxy: the certificate of \(target) \(certificateLoaded ? "loaded" : "did not load")")
        XCTAssertTrue(certificateLoaded, "The certificate did not load through the proxy")
        protections.closeConnectionDetails()

        Self.mark("proxy/tab-requests")
        app.open(try Self.openURL(scheme: scheme, page: "http://requests.totus.test/"))
        let image = app.webViews.images["Totus test image"]
        guard image.waitForExistence(timeout: 60) else {
            XCTFail("The tab requests page did not load")
            return
        }
        for item in [String.ContextMenuCopyImage, String.ContextMenuSaveImage] {
            chooseFromMenu(of: image, item, in: app)
        }

        let downloadNow = app.tables["Context Menu"].buttons[StandardImageIdentifiers.Large.download]
        app.webViews.links["Download the test file"].tap()
        XCTAssertTrue(downloadNow.waitForExistence(timeout: 30), "The download was not offered")
        downloadNow.tap()
        Self.idle(10, "the download")

        // With Wallet the pass, which is not signed, cannot be added and the app says so; without it, it downloads.
        app.webViews.links["Add the test pass"].tap()
        let start = Date()
        while Date().timeIntervalSince(start) < 30 {
            if downloadNow.exists {
                downloadNow.tap()
                break
            }
            if app.alerts.firstMatch.exists {
                Self.dismissSystemOrAppAlert(in: app)
                break
            }
            Self.idle(1, "the pass")
        }
        Self.idle(5, "after the pass")

        ToolbarScreen(app: app).tapSettingsMenuButton()
        app.cells["MainMenu.TotusDeveloperTools"].waitAndTap()
        element("TotusDevTools.Source", in: app).waitAndTap()
        if app.segmentedControls.buttons.count > 1 {
            app.segmentedControls.buttons.element(boundBy: 1).tap()
        }
        element("TotusDevTools.LoadOriginal", in: app).waitAndTap()
        Self.idle(10, "the original HTML")
        goBack(app)
        element("TotusDevTools.Done", in: app).waitAndTap()
    }

    /// Opens the privacy self-check from the profiles page in a new tab of the default profile, which has the proxy,
    /// and checks it finds WebRTC and WebTransport off in every frame and in a worker.
    private func checkSelfCheckPage(_ app: XCUIApplication) {
        guard openSettings(app), open("TotusProfiles.Setting", in: app) else { return }
        let row = element("TotusProfiles.Row.Default", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The profiles page did not open")
        chooseFromMenu(of: row, "Open Privacy Self-Check", in: app)
        guard Self.waitForPage(app, text: "Details:", timeout: 60, "the self-check page") else {
            XCTFail("The self-check page did not finish")
            return
        }
        let details = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Details:'"))
            .firstMatch.label
        let verdict = app.webViews.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH 'WebRTC and WebTransport are off everywhere'")).firstMatch
        print("SelfCheck: \(details)")
        XCTAssertFalse(details.contains("yes") || details.contains("unknown"), "The self-check found \(details)")
        XCTAssertTrue(verdict.exists, "The self-check does not say everything is off")
    }

    /// Checks the page and a worker read the language the request header sends, then prints all three with Chinese as
    /// the app's language, as if it were set in iOS Settings. Returns the app relaunched in the system's language.
    private func checkLanguages(_ app: XCUIApplication, proxy: String) throws -> XCUIApplication {
        let languages = try readLanguagePage(app, "in the app's language")
        if !languages.isEmpty {
            XCTAssertEqual(
                Set(languages.map(Self.firstLanguage)).count,
                1,
                "The page or its worker reads another language than the request header: \(languages)"
            )
        }
        app.terminate()
        let chinese = Self.makeApp(proxy: proxy, languages: ["zh-Hans"])
        Self.mark("proxy/language-app")
        chinese.launch()
        _ = try readLanguagePage(chinese, "with Chinese as the app's language")
        chinese.terminate()
        let relaunched = Self.makeApp(proxy: proxy)
        relaunched.launch()
        return relaunched
    }

    /// Opens test_proxy.py's language page and returns its lines: the request's Accept-Language header, then the
    /// languages the page and a worker read, each as `<label>: <language> [<languages>] <locale>`.
    private func readLanguagePage(_ app: XCUIApplication, _ description: String) throws -> [String] {
        app.open(try Self.openURL(scheme: scheme, page: "http://language.totus.test/?\(UUID().uuidString)"))
        guard Self.waitForPage(app, text: "Finished: language", timeout: 120, "the language page \(description)") else {
            XCTFail("The language page did not finish \(description)")
            return []
        }
        let lines = ["Header:", "Page:", "Worker:"].map { prefix in
            app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch.label
        }
        lines.forEach { print("Language: \(description): \($0)") }
        return lines
    }

    /// The first language on a line of the language page: `en-us` for `Header: en-US,en;q=0.9` and for
    /// `Page: en-US [en-US] en-US`.
    private static func firstLanguage(_ line: String) -> String {
        let value = line.split(separator: " ").dropFirst().first ?? ""
        return value.split(whereSeparator: { ",;".contains($0) }).first?.lowercased() ?? ""
    }

    /// Long-presses `element` and chooses `item` from its menu, pressing again once if the menu does not show it.
    /// The menu of a link previews the link's page, so it may take a while to settle.
    private func chooseFromMenu(of element: XCUIElement, _ item: String, in app: XCUIApplication) {
        let button = app.buttons[item]
        for attempt in 1...2 {
            element.press(forDuration: 1.5)
            if button.waitForExistence(timeout: 20) {
                button.tap()
                _ = button.waitForNonExistence(timeout: 10)
                Self.idle(5, item)
                Self.dismissSystemOrAppAlert(in: app)
                return
            }
            let labels = app.buttons.allElementsBoundByIndex.map { $0.label }.filter { !$0.isEmpty }
            print("Proxy: press \(attempt) on \(element.label) showed no \(item) item; buttons: \(labels)")
            Self.dismissSystemOrAppAlert(in: app)
        }
        XCTFail("The menu of \(element.label) has no \(item) item")
    }

    /// Dismisses the Photos permission alert, then the alert the app shows, if any. CI grants Photos access before
    /// the UI tests, so the permission alert shows only when that grant did not hold.
    private static func dismissSystemOrAppAlert(in app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = springboard.alerts.matching(NSPredicate(format: "label CONTAINS[c] 'Photos'")).firstMatch
        if permission.waitForExistence(timeout: 3) {
            print("Proxy: the Photos permission alert showed although CI granted access: \(permission.label)")
            button(in: permission, titled: ["Don’t Allow", "Don't Allow"])?.tap()
        }
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            print("Proxy: dismissed the alert \(alert.label)")
            button(in: alert, titled: ["OK"])?.tap()
        }
    }

    /// The button of `alert` titled one of `titles` that can be tapped, looked for in that alert only. The Photos
    /// alert of iOS 27 holds its buttons twice.
    private static func button(in alert: XCUIElement, titled titles: [String]) -> XCUIElement? {
        let buttons = alert.buttons.matching(NSPredicate(format: "label IN %@", titles)).allElementsBoundByIndex
        return buttons.first { $0.isHittable } ?? buttons.first
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    // MARK: Settings walk

    private func openSettings(_ app: XCUIApplication) -> Bool {
        if settingsRoot(app).exists { return true }
        ToolbarScreen(app: app).openSettingsFromMenu()
        let opened = settingsRoot(app).waitForExistence(timeout: 20)
        XCTAssertTrue(opened, "Settings did not open")
        return opened
    }

    private func settingsRoot(_ app: XCUIApplication) -> XCUIElement {
        app.tables[AccessibilityIdentifiers.Settings.tableViewController]
    }

    /// The identifier, or the label when there is none, of every row on the current page that is not a switch.
    /// Hidden cells (the browser's, under the Settings sheet) are left out.
    private func rowKeys(_ app: XCUIApplication) -> [String] {
        var keys: [String] = []
        var unchanged = 0
        while unchanged < 2 && keys.count < 100 {
            let count = keys.count
            for cell in app.cells.allElementsBoundByIndex
            where cell.exists && cell.isHittable && !cell.switches.firstMatch.exists {
                let key = cell.identifier.isEmpty ? cell.label : cell.identifier
                if !key.isEmpty && !keys.contains(key) && !Self.skippedRows.contains(key) {
                    keys.append(key)
                }
            }
            unchanged = keys.count == count ? unchanged + 1 : 0
            scroll(app, up: true)
        }
        for _ in 0..<8 where !isShowing(keys.first, in: app) { scroll(app, up: false) }
        return keys
    }

    /// Whether the row `key` is on screen, or true without a row to look for. Scrolling back stops at the page's first
    /// row: a swipe down at the top pulls the Settings sheet away.
    private func isShowing(_ key: String?, in app: XCUIApplication) -> Bool {
        guard let key else { return true }
        let cell = app.cells[key].firstMatch
        return cell.exists && cell.isHittable
    }

    /// Scrolls the page's table or collection view; does nothing on a page without one.
    private func scroll(_ app: XCUIApplication, up: Bool) {
        let list = app.tables.firstMatch.exists ? app.tables.firstMatch : app.collectionViews.firstMatch
        guard list.exists else { return }
        if up {
            list.swipeUp()
        } else {
            list.swipeDown()
        }
    }

    /// Taps the row `key`, scrolling to it: towards the end of the page first, then back, no further than the page's
    /// first row `top`. Gives up at once when Settings is no longer showing. A row under the navigation bar is dragged
    /// clear of it first, twice at most.
    private func open(_ key: String, top: String? = nil, in app: XCUIApplication) -> Bool {
        let cell = app.cells[key].firstMatch
        var scrolled = false
        var uncovered = 0
        for attempt in 0..<20 {
            if scrolled { waitUntilStill(cell) }
            if cell.exists && cell.isHittable {
                guard uncovered < 2, isUnderBar(cell, in: app) else {
                    cell.tap()
                    return true
                }
                uncover(cell, in: app)
                uncovered += 1
                scrolled = true
                continue
            }
            let up = attempt < 8
            guard app.navigationBars.firstMatch.exists, up || !isShowing(top, in: app) else { break }
            scroll(app, up: up)
            scrolled = true
        }
        print("Settings walk could not reach \(key): \(walkState(of: cell, in: app))")
        if !describedScreen {
            describedScreen = true
            for line in app.debugDescription.split(separator: "\n").prefix(60) {
                print("Settings walk screen: \(line)")
            }
        }
        return false
    }

    /// Whether the navigation bar covers the top of `cell`. A row the page has scrolled under the bar counts as
    /// hittable, but a tap on it lands on the bar.
    private func isUnderBar(_ cell: XCUIElement, in app: XCUIApplication) -> Bool {
        let bar = app.navigationBars.firstMatch
        return bar.exists && cell.frame.minY < bar.frame.maxY
    }

    /// Drags the page slowly down until `cell` sits a row below the navigation bar, without flinging it to the top,
    /// where a swipe down pulls the Settings sheet away.
    private func uncover(_ cell: XCUIElement, in app: XCUIApplication) {
        let bar = app.navigationBars.firstMatch.frame
        let row = cell.frame
        print("Settings walk: \(cell.identifier) at \(row) is under the navigation bar at \(bar); dragging it down")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: row.midX, dy: bar.maxY + 2 * row.height))
        let end = start.withOffset(CGVector(dx: 0, dy: bar.maxY - row.minY + row.height))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// Waits up to two seconds for `cell` to stop moving: a tap on a table that is still scrolling after a swipe
    /// stops the scrolling instead of opening the row.
    private func waitUntilStill(_ cell: XCUIElement) {
        guard cell.exists else { return }
        var frame = cell.frame
        for _ in 0..<8 {
            Self.idle(0.25, "for the page to stop scrolling")
            guard cell.exists else { return }
            let next = cell.frame
            if next == frame { return }
            frame = next
        }
        print("Settings walk: \(cell.identifier) still moved 2 s after the swipe")
    }

    /// What the walk sees when a row is out of reach, to tell a covered page from a closed one.
    private func walkState(of cell: XCUIElement, in app: XCUIApplication) -> String {
        let bar = app.navigationBars.firstMatch
        let row = cell.exists ? "at \(cell.frame), hittable \(cell.isHittable)" : "missing"
        return "app state \(app.state.rawValue), page \(bar.exists ? "\(bar.identifier) at \(bar.frame)" : "none"), "
            + "Settings \(settingsRoot(app).exists ? "open" : "closed"), \(app.tables.count) tables, "
            + "\(app.collectionViews.count) collection views, \(app.cells.count) cells, row \(row), "
            + "\(app.alerts.count) alerts, \(app.sheets.count) sheets"
    }

    /// Opens each row of the page `row` opened, and returns the pages that took the walk one level deeper. The walk
    /// leaves the page after two consecutive rows it cannot reach.
    private func walkChildren(of row: String, top: String?, in app: XCUIApplication, deadline: Date) -> [String] {
        // A tap during the previous page's animation can leave the first Settings page showing: tap the row again.
        if !settingsRoot(app).waitForNonExistence(timeout: 5) {
            print("Settings walk: \(row) did not open a page; tapping it again. "
                  + walkState(of: app.cells[row].firstMatch, in: app))
            guard open(row, top: top, in: app), settingsRoot(app).waitForNonExistence(timeout: 5) else {
                print("Settings walk: \(row) did not open a page. \(walkState(of: app.cells[row].firstMatch, in: app))")
                return []
            }
        }
        let page = app.navigationBars.firstMatch.identifier
        var visited: [String] = []
        let children = rowKeys(app)
        print("Settings walk: \(row) has rows \(children.joined(separator: ", "))")
        var unreachable = 0
        for child in children where Date() < deadline && unreachable < 2 {
            guard open(child, top: children.first, in: app) else {
                unreachable += 1
                continue
            }
            unreachable = 0
            Self.mark("settings/\(row)/\(child)")
            if Self.authenticatedRows.contains(child) {
                waitForAuthenticatedPage(child, leaving: page, in: app)
            } else {
                unlockIfAsked()
            }
            Self.idle(2, "\(row)/\(child)")
            dismissAlerts(app)
            if app.navigationBars.firstMatch.identifier != page {
                visited.append("\(row)/\(child)")
                goBack(app)
            }
            if app.navigationBars.firstMatch.identifier != page { break }
        }
        return visited
    }

    /// Waits up to a minute for the page of a row that asks for the passcode first, answering the prompt when it
    /// comes. On CI the prompt can take many seconds to appear, and a tap can go unanswered: the row is tapped once
    /// more if neither the prompt nor the page has come after 20 seconds.
    /// Prints when the prompt came and was answered, with the time of day, to compare with the simulator's log.
    private func waitForAuthenticatedPage(_ child: String, leaving page: String, in app: XCUIApplication) {
        let start = Date()
        var tappedAgain = false
        print("Settings walk: \(child) tapped at \(Self.timeOfDay(start))")
        while Date().timeIntervalSince(start) < 60 && app.navigationBars.firstMatch.identifier == page {
            let asked = Date()
            if unlockIfAsked() {
                print("Settings walk: passcode prompt for \(child) came \(Self.elapsed(since: start)) after the tap, "
                      + "answered at \(Self.timeOfDay(Date())) (\(Self.elapsed(since: asked)) after it was looked for)")
                continue
            }
            if !tappedAgain && Date().timeIntervalSince(start) > 20 {
                tappedAgain = true
                print("Settings walk: neither \(child) nor a passcode prompt after 20 s; tapping it again at "
                      + Self.timeOfDay(Date()))
                _ = open(child, in: app)
            }
        }
        let outcome = app.navigationBars.firstMatch.identifier != page ? "opened" : "did not open"
        print("Settings walk: \(child) \(outcome) after \(Int(Date().timeIntervalSince(start))) s, at "
              + Self.timeOfDay(Date()))
    }

    private static func timeOfDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    private static func elapsed(since date: Date) -> String {
        String(format: "%.1f s", Date().timeIntervalSince(date))
    }

    /// Answers the system's passcode prompt, which pages with passwords or payment methods show first. The simulator
    /// accepts any passcode. Returns whether a prompt came.
    @discardableResult
    private func unlockIfAsked(timeout: TimeInterval = 3) -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let passcode = springboard.otherElements.secureTextFields.firstMatch
        guard passcode.waitForExistence(timeout: timeout) else { return false }
        for _ in 0..<3 where passcode.exists {
            passcode.tap()
            passcode.typeText("0000\n")
            if passcode.waitForNonExistence(timeout: 5) { break }
        }
        return true
    }

    private func dismissAlerts(_ app: XCUIApplication) {
        for container in [app.alerts.firstMatch, app.sheets.firstMatch] where container.exists {
            let cancel = container.buttons["Cancel"]
            let count = container.buttons.count
            if cancel.exists {
                cancel.tap()
            } else if count > 0 {
                container.buttons.element(boundBy: count - 1).tap()
            }
        }
    }

    private func goBack(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["BackButton"]
        if back.exists {
            back.tap()
        } else if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    /// Opens the row `key` of the first Settings page, reopening Settings once if it has closed.
    private func openFromRoot(_ key: String, top: String?, in app: XCUIApplication) -> Bool {
        if open(key, top: top, in: app) { return true }
        guard !settingsRoot(app).exists, returnToRoot(app) else { return false }
        return open(key, top: top, in: app)
    }

    /// Returns to the first Settings page, reopening Settings if a row left it.
    private func returnToRoot(_ app: XCUIApplication) -> Bool {
        for _ in 0..<5 {
            dismissAlerts(app)
            if settingsRoot(app).exists && settingsRoot(app).isHittable { return true }
            guard app.navigationBars.buttons.firstMatch.exists else { break }
            goBack(app)
        }
        if settingsRoot(app).waitForExistence(timeout: 3) { return true }
        print("Settings walk left Settings; reopening it")
        return openSettings(app)
    }

    // MARK: Helpers

    /// - Parameters:
    ///   - proxy: the default profile's proxy, as a URL such as `http://127.0.0.1:8080`.
    ///   - languages: the app's languages, in place of the system's.
    private static func makeApp(proxy: String? = nil, languages: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            LaunchArguments.Test,
            LaunchArguments.SkipIntro,
            LaunchArguments.SkipWhatsNew,
            LaunchArguments.SkipETPCoverSheet,
            LaunchArguments.SkipContextualHints,
            LaunchArguments.SkipTermsOfUse,
            LaunchArguments.SkipDefaultBrowserOnboarding,
            LaunchArguments.TotusAddTestCreditCard,
        ]
        if let proxy {
            app.launchArguments.append(LaunchArguments.TotusTestProxyPrefix + proxy)
        }
        if !languages.isEmpty {
            app.launchArguments += ["-AppleLanguages", "(\(languages.joined(separator: ", ")))"]
        }
        return app
    }

    /// Resets the profile list test8ProfileListDamaged leaves unreadable when it stops early: the scenarios after it
    /// could not start the app.
    private static func resetUnreadableProfileList() {
        mark("profile-list-recovery")
        let app = makeApp()
        app.terminate()
        app.launch()
        let reset = app.buttons["TotusProfileList.Reset"].firstMatch
        guard reset.waitForExistence(timeout: 30) else { return }
        reset.tap()
        let confirm = app.buttons["TotusProfileList.ResetConfirm"].firstMatch
        if confirm.waitForExistence(timeout: 10) {
            confirm.tap()
            idle(5, "after resetting the profile list")
        }
        app.terminate()
    }

    private static func isShown(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable
    }

    private static func mark(_ phase: String) {
        print("TOTUS-PHASE \(Date().timeIntervalSince1970) \(phase)")
    }

    /// Prints the alerts, web views, buttons and texts on screen in the profile list scenario.
    private static func printProfileListScreen(_ app: XCUIApplication, _ moment: String) {
        print("ProfileList: the screen \(moment):")
        let screen = app.debugDescription.split(separator: "\n").filter { line in
            ["Alert", "WebView", "Button", "StaticText"].contains { line.contains($0) }
        }
        screen.prefix(60).forEach { print("ProfileList: \($0)") }
    }

    /// Waits until the address bar shows `host` and the web view shows text that is neither the error page's nor,
    /// when `previousText` is given, the previous page's, and prints how long that took and what the web views
    /// showed. Other sites' pages are checked this way rather than by their wording or links, which change.
    /// Stops early at the error page. Each look reads the web views from one snapshot, and a load counts only when
    /// a second look a few seconds later agrees: the error page's texts can appear one at a time while it renders.
    /// - Parameter previousText: the start of a text of the page shown before, in case the new page opens in its tab.
    private static func waitForLoad(_ app: XCUIApplication,
                                    host: String,
                                    replacing previousText: String? = nil,
                                    timeout: TimeInterval,
                                    _ description: String) -> Bool {
        let start = Date()
        let bar = app.textFields[AccessibilityIdentifiers.Browser.AddressToolbar.searchTextField]
        var outcome: String?
        while outcome == nil && Date().timeIntervalSince(start) < timeout {
            if (bar.value as? String)?.contains(host) ?? false {
                outcome = webViewContent(app).outcome(replacing: previousText)
                if outcome == "loaded" {
                    idle(3, description)
                    outcome = webViewContent(app).outcome(replacing: previousText)
                }
            }
            if outcome == nil { idle(1, description) }
        }
        let seconds = Int(Date().timeIntervalSince(start))
        let shown = webViewContent(app).texts.prefix(10)
        print("Proxy: \(description) \(outcome ?? "not loaded") after \(seconds) s; the address bar holds "
              + "\(bar.value ?? "nothing"), the web views show \(shown)")
        return outcome == "loaded"
    }

    /// The texts of the web views on screen, and whether one of them shows the error page.
    private struct WebViewContent {
        var texts: [String] = []
        var showsErrorPage = false

        /// "showed the error page", "loaded" when the web views show a text that is not the previous page's, or nil.
        func outcome(replacing previousText: String?) -> String? {
            if showsErrorPage { return "showed the error page" }
            guard !texts.isEmpty else { return nil }
            if let previousText, texts.contains(where: { $0.hasPrefix(previousText) }) { return nil }
            return "loaded"
        }
    }

    private static func webViewContent(_ app: XCUIApplication) -> WebViewContent {
        var content = WebViewContent()
        guard let snapshot = try? app.snapshot() else { return content }
        func visit(_ element: XCUIElementSnapshot, inWebView: Bool) {
            let inside = inWebView || element.elementType == .webView
            if inside && element.elementType == .staticText {
                content.texts.append(element.label)
                if element.label.contains("ErrorDomain") { content.showsErrorPage = true }
            } else if inside && element.elementType == .button && element.label == String.ErrorPageTryAgain {
                content.showsErrorPage = true
            }
            element.children.forEach { visit($0, inWebView: inside) }
        }
        visit(snapshot, inWebView: false)
        return content
    }

    /// Waits for a web view text that starts with `text`, and prints how long that took or what the web views
    /// showed instead.
    private static func waitForPage(_ app: XCUIApplication,
                                    text: String,
                                    timeout: TimeInterval,
                                    _ description: String) -> Bool {
        let start = Date()
        let found = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
            .waitForExistence(timeout: timeout)
        let seconds = Int(Date().timeIntervalSince(start))
        if found {
            print("Proxy: \(description) loaded after \(seconds) s")
        } else {
            let shown = app.webViews.staticTexts.allElementsBoundByIndex.prefix(10).map(\.label)
            print("Proxy: \(description) not loaded after \(seconds) s; the web views show \(shown)")
        }
        return found
    }

    private static func idle(_ seconds: TimeInterval, _ description: String) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Idle \(description)")], timeout: seconds)
    }

    private static func openURL(scheme: String, page: String) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open-url"
        components.queryItems = [URLQueryItem(name: "url", value: page)]
        return try XCTUnwrap(components.url)
    }
}
