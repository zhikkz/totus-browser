// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import WebKit

/// Starts Eruda, the in-page developer console, in web views, and keeps what the native panel shows about
/// each tab's main document.
///
/// Eruda runs in the page's content world, because a console has to see the page's own objects and output.
/// There is no message handler: the app calls into the page, never the other way, through a non-enumerable
/// window property whose name is random for each launch.
///
/// On a page whose Content-Security-Policy asks for violation reports, Eruda waits for the user: it does not
/// start with the page, and `show(in:)` refuses until `allowReports(in:)`.
///
/// `close(in:reinject:)` removes Eruda from the page, and the tab's next pages do not start it until it is opened
/// again, even when it starts on every page.
@MainActor
final class TotusDevTools {
    static let shared = TotusDevTools()

    /// What closing Eruda left in the page.
    enum CloseResult: Equatable {
        /// Eruda and everything it added are gone, and what it replaced in the page is back.
        case removed
        /// The page did not have Eruda.
        case notRunning
        /// Eruda is gone, but these page globals (or the error that stopped it) are not as they were: the page has to
        /// be reloaded.
        case leftovers([String])
    }

    /// The window property that holds the in-page API.
    let name: String
    private(set) var prefs: Prefs?
    private let loadScript: () -> TotusDevToolsScript?
    private lazy var script: TotusDevToolsScript? = loadScript()
    private var sources: [TotusDevToolsScript.Options: String] = [:]
    private let attachedWebViews = NSHashTable<WKWebView>.weakObjects()
    /// Web views the user closed Eruda in: their next pages do not start it until it is opened again.
    private let closedWebViews = NSHashTable<WKWebView>.weakObjects()
    /// Web views whose user content controller holds Eruda's user script.
    private let scriptedWebViews = NSHashTable<WKWebView>.weakObjects()
    private let responses = NSMapTable<WKWebView, ResponseBox>.weakToStrongObjects()
    private let logger: Logger

    private final class ResponseBox {
        let response: TotusDocumentResponse
        /// The user agreed to start Eruda on this page although its site may receive violation reports.
        var allowsReports = false

        init(_ response: TotusDocumentResponse) {
            self.response = response
        }
    }

    init(name: String = TotusDevTools.randomName(),
         prefs: Prefs? = nil,
         logger: Logger = DefaultLogger.shared,
         loadScript: @escaping () -> TotusDevToolsScript? = { TotusDevToolsScript(bundle: .main) }) {
        self.name = name
        self.prefs = prefs
        self.logger = logger
        self.loadScript = loadScript
    }

    nonisolated static func randomName() -> String {
        let characters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "_" + String((0..<24).compactMap { _ in characters.randomElement() })
    }

    /// Called once at launch with the default profile's prefs, where the settings and feature flag are kept.
    func configure(prefs: Prefs) {
        self.prefs = prefs
    }

    var settings: TotusDevToolsSettings {
        TotusDevToolsSettings(prefs: prefs)
    }

    var isEnabled: Bool {
        TotusFeatureFlags(prefs: prefs).isEnabled(.developerTools)
    }

    var allowsWebInspector: Bool {
        isEnabled && settings.allowsWebInspector
    }

    // MARK: - Injection

    /// Whether pages in `webView` start Eruda as they load: in tabs the tools were opened in, or on every page except
    /// in tabs it was closed in, unless the page waits for the user's consent to violation reports.
    func shouldInject(into webView: WKWebView) -> Bool {
        let starts = attachedWebViews.contains(webView)
            || settings.startsOnEveryPage && !closedWebViews.contains(webView)
        return isEnabled && starts && !needsReportConsent(in: webView)
    }

    /// Whether Eruda waits for the user before it starts on the page in `webView`: the page's
    /// Content-Security-Policy asks for violation reports, and the user has not agreed to open Eruda anyway.
    func needsReportConsent(in webView: WKWebView) -> Bool {
        guard let box = responses.object(forKey: webView) else { return false }
        return !box.allowsReports && !box.response.reportDestinations.isEmpty
    }

    /// The user agreed to open Eruda on the page in `webView` although its site may receive violation reports.
    /// Holds for this page only; the next page asks again.
    func allowReports(in webView: WKWebView) {
        responses.object(forKey: webView)?.allowsReports = true
        addUserScriptIfNeeded(to: webView)
    }

    func isAttached(_ webView: WKWebView) -> Bool {
        attachedWebViews.contains(webView)
    }

    /// Adds the user script that starts Eruda if `webView` should have it. `UserScriptManager` calls this
    /// after it replaces a web view's user scripts.
    func injectIfNeeded(into webView: WKWebView) {
        scriptedWebViews.remove(webView)
        addUserScriptIfNeeded(to: webView)
    }

    private func addUserScriptIfNeeded(to webView: WKWebView) {
        guard shouldInject(into: webView), !scriptedWebViews.contains(webView), let userScript = userScript() else {
            return
        }
        webView.configuration.userContentController.addUserScript(userScript)
        scriptedWebViews.add(webView)
    }

    func userScript() -> WKUserScript? {
        guard let source = source(show: false) else { return nil }
        return WKUserScript.createInPageContentWorld(source: source,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: true)
    }

    /// Opens Eruda in the page and keeps starting it on the next pages of this web view.
    @discardableResult
    func show(in webView: WKWebView) async -> Bool {
        guard isEnabled, !needsReportConsent(in: webView), let source = source(show: true) else { return false }
        attach(webView)
        do {
            _ = try await webView.callAsyncJavaScript(source + "\nreturn true;", contentWorld: .page)
        } catch {
            logger.log("Could not start Eruda: \(error)", level: .warning, category: .webview)
            return false
        }
        await sendDocument(to: webView)
        return true
    }

    /// Shows or hides Eruda; starts it first if the page does not have it yet.
    func toggle(in webView: WKWebView) async {
        guard isEnabled else { return }
        let toggled = try? await webView.callAsyncJavaScript(
            "const api = window[name]; if (!api || !api.isStarted()) { return false; } api.toggle(); return true;",
            arguments: ["name": name],
            contentWorld: .page) as? Bool
        if toggled != true {
            await show(in: webView)
        }
    }

    /// Hides Eruda's panel; its floating button stays if it is shown.
    func hide(in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "const api = window[name]; if (api) { api.hide(); }",
            arguments: ["name": name],
            contentWorld: .page)
    }

    /// Removes Eruda from the page in `webView`, and stops starting it on the tab's next pages until it is opened
    /// again. `reinject` replaces the web view's user scripts, which takes Eruda's out.
    func close(in webView: WKWebView, reinject: () -> Void) async -> CloseResult {
        attachedWebViews.remove(webView)
        closedWebViews.add(webView)
        if scriptedWebViews.contains(webView) {
            reinject()
        }
        do {
            let value = try await webView.callAsyncJavaScript(
                "const api = window[name]; return api ? api.destroy() : null;",
                arguments: ["name": name],
                contentWorld: .page)
            return Self.closeResult(from: value)
        } catch {
            logger.log("Could not remove Eruda: \(error)", level: .warning, category: .webview)
            return .leftovers([error.localizedDescription])
        }
    }

    /// Reads what the page's `destroy()` returned: nil when the page had no Eruda.
    static func closeResult(from value: Any?) -> CloseResult {
        guard let value, !(value is NSNull) else { return .notRunning }
        guard let result = value as? [String: Any], let clean = result["clean"] as? Bool else {
            return .leftovers(["\(value)"])
        }
        let leftovers = result["leftovers"] as? [String] ?? []
        return clean && leftovers.isEmpty ? .removed : .leftovers(leftovers)
    }

    func isClosed(_ webView: WKWebView) -> Bool {
        closedWebViews.contains(webView)
    }

    func isStarted(in webView: WKWebView) async -> Bool {
        let started = try? await webView.callAsyncJavaScript(
            "const api = window[name]; return api ? api.isStarted() : false;",
            arguments: ["name": name],
            contentWorld: .page) as? Bool
        return started == true
    }

    private func attach(_ webView: WKWebView) {
        closedWebViews.remove(webView)
        attachedWebViews.add(webView)
        addUserScriptIfNeeded(to: webView)
    }

    private func source(show: Bool) -> String? {
        guard let script else { return nil }
        let options = TotusDevToolsScript.Options(entryButton: settings.showsEntryButton,
                                                  show: show,
                                                  strings: .localized)
        if let source = sources[options] {
            return source
        }
        do {
            let source = try script.source(name: name, options: options)
            sources[options] = source
            return source
        } catch {
            logger.log("Could not build the Eruda script: \(error)", level: .warning, category: .webview)
            return nil
        }
    }

    // MARK: - Document responses

    /// Keeps the response of the main document `webView` is loading. Called before the document starts, so
    /// Eruda's user script can still be taken out for a page that asks for violation reports (`reinject`
    /// replaces the web view's user scripts), or put back for one that does not.
    func record(_ response: URLResponse, for webView: WKWebView, reinject: () -> Void) {
        guard isEnabled else { return }
        responses.setObject(ResponseBox(TotusDocumentResponse(response: response)), forKey: webView)
        if scriptedWebViews.contains(webView), !shouldInject(into: webView) {
            reinject()
            if scriptedWebViews.contains(webView) {
                logger.log("Eruda's user script is still in a web view that should not start it",
                           level: .warning,
                           category: .webview)
            }
        } else {
            addUserScriptIfNeeded(to: webView)
        }
    }

    func response(for webView: WKWebView) -> TotusDocumentResponse? {
        responses.object(forKey: webView)?.response
    }

    /// Hands the recorded response to Eruda's Totus panel once the page has loaded.
    func didFinishNavigation(in webView: WKWebView) {
        guard shouldInject(into: webView) else { return }
        Task {
            await sendDocument(to: webView)
        }
    }

    private func sendDocument(to webView: WKWebView) async {
        guard let response = response(for: webView),
              Self.withoutFragment(response.url) == webView.url.map({ Self.withoutFragment($0.absoluteString) })
        else { return }
        _ = try? await webView.callAsyncJavaScript(
            "const api = window[name]; if (!api) { return false; } api.setDocument(response); return true;",
            arguments: ["name": name, "response": response.pageValue],
            contentWorld: .page)
    }

    /// A response belongs to the page shown if the addresses match apart from the fragment; after a
    /// same-document navigation that changed the path, it is not sent.
    static func withoutFragment(_ address: String) -> String {
        address.components(separatedBy: "#")[0]
    }

    // MARK: - Settings

    /// Applies changed settings to open tabs: their user scripts are replaced, and Web Inspector follows its
    /// switch.
    func settingsDidChange(tabs: [Tab]) {
        for tab in tabs {
            tab.webView?.isInspectable = allowsWebInspector
            tab.totusReinjectUserScripts()
        }
    }
}

extension Tab {
    /// Replaces the web view's user scripts, as changing night mode does.
    func totusReinjectUserScripts() {
        guard let webView else { return }
        UserScriptManager.shared.injectUserScriptsIntoWebView(
            webView,
            nightMode: nightMode,
            noImageMode: noImageMode,
            backgroundAudio: featureFlagsProvider.isEnabled(.backgroundAudio)
                && BackgroundAudioHelper.isEnabled(profile.prefs)
        )
    }
}
