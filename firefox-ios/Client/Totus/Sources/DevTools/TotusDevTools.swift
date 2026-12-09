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
@MainActor
final class TotusDevTools {
    static let shared = TotusDevTools()

    /// The window property that holds the in-page API.
    let name: String
    private(set) var prefs: Prefs?
    private let loadScript: () -> TotusDevToolsScript?
    private lazy var script: TotusDevToolsScript? = loadScript()
    private var sources: [TotusDevToolsScript.Options: String] = [:]
    private let attachedWebViews = NSHashTable<WKWebView>.weakObjects()
    private let responses = NSMapTable<WKWebView, ResponseBox>.weakToStrongObjects()
    private let logger: Logger

    private final class ResponseBox {
        let response: TotusDocumentResponse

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

    /// Whether pages in `webView` start Eruda as they load: on every page, or in tabs the tools were opened in.
    func shouldInject(into webView: WKWebView) -> Bool {
        isEnabled && (settings.startsOnEveryPage || attachedWebViews.contains(webView))
    }

    func isAttached(_ webView: WKWebView) -> Bool {
        attachedWebViews.contains(webView)
    }

    /// Adds the user script that starts Eruda if `webView` should have it. `UserScriptManager` calls this
    /// after it replaces a web view's user scripts.
    func injectIfNeeded(into webView: WKWebView) {
        guard shouldInject(into: webView), let userScript = userScript() else { return }
        webView.configuration.userContentController.addUserScript(userScript)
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
        guard isEnabled, let source = source(show: true) else { return false }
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

    func isStarted(in webView: WKWebView) async -> Bool {
        let started = try? await webView.callAsyncJavaScript(
            "const api = window[name]; return api ? api.isStarted() : false;",
            arguments: ["name": name],
            contentWorld: .page) as? Bool
        return started == true
    }

    private func attach(_ webView: WKWebView) {
        let wasInjected = shouldInject(into: webView)
        attachedWebViews.add(webView)
        if !wasInjected, let userScript = userScript() {
            webView.configuration.userContentController.addUserScript(userScript)
        }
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

    /// Keeps the response of the main document `webView` is loading.
    func record(_ response: URLResponse, for webView: WKWebView) {
        guard isEnabled else { return }
        responses.setObject(ResponseBox(TotusDocumentResponse(response: response)), forKey: webView)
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
