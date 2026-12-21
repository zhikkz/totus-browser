// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import WebKit

/// Gives the pages of a profile that uses a fingerprint the values of its settings, through a script in the page's
/// content world that runs at document start in every frame. There is no message handler: the script only replaces
/// what pages read, and never calls the app.
@MainActor
final class TotusFingerprint {
    static let shared = TotusFingerprint()

    /// Lets the script tell whether a frame already has it. Random for each launch, so pages cannot ask.
    let token: String
    private(set) var prefs: Prefs?
    private let loadScript: () -> TotusFingerprintScript?
    private lazy var script: TotusFingerprintScript? = loadScript()
    private var sources: [TotusFingerprintScript.Config: String] = [:]
    private let logger: Logger

    init(token: String = UUID().uuidString,
         prefs: Prefs? = nil,
         logger: Logger = DefaultLogger.shared,
         loadScript: @escaping () -> TotusFingerprintScript? = { TotusFingerprintScript(bundle: .main) }) {
        self.token = token
        self.prefs = prefs
        self.logger = logger
        self.loadScript = loadScript
    }

    /// Called once at launch with the default profile's prefs, where the feature flag is kept.
    func configure(prefs: Prefs) {
        self.prefs = prefs
    }

    var isEnabled: Bool {
        TotusFeatureFlags(prefs: prefs).isEnabled(.fingerprint)
    }

    /// The time zone the pages of `policy` read in place of the system's.
    func timeZone(for policy: TotusPagePolicy) -> String? {
        isEnabled ? policy.fingerprint?.validTimeZone : nil
    }

    /// The script for pages with these settings; nil when they read the real values or need only the time zone.
    func userScript(for settings: TotusFingerprintSettings?) -> WKUserScript? {
        guard isEnabled, let settings, settings.isEnabled, settings.needsScript,
              let source = source(for: settings) else { return nil }
        return WKUserScript.createInPageContentWorld(source: source,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: false)
    }

    /// Adds the script to the web view if its profile uses a fingerprint. `UserScriptManager` calls this after it
    /// replaces a web view's user scripts.
    func injectIfNeeded(into webView: WKWebView, policy: TotusPagePolicy? = nil) {
        guard let userScript = userScript(for: (policy ?? TotusPagePolicy.of(webView)).fingerprint) else { return }
        webView.configuration.userContentController.addUserScript(userScript)
    }

    private func source(for settings: TotusFingerprintSettings) -> String? {
        let config = TotusFingerprintScript.Config(settings: settings, token: token)
        if let source = sources[config] { return source }
        guard let script else {
            logger.log("The fingerprint script is missing from the bundle", level: .fatal, category: .webview)
            return nil
        }
        do {
            let source = try script.source(config: config)
            sources[config] = source
            return source
        } catch {
            logger.log("Could not build the fingerprint script: \(error)", level: .fatal, category: .webview)
            return nil
        }
    }
}
