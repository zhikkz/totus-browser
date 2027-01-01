// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import WebKit

/// What `TotusMediaPage.js` reads: the name of the events it reports with and the token they carry.
struct TotusMediaPageConfig: Encodable, Equatable, Sendable {
    let event: String
    let token: String
}

/// What `TotusMediaCollector.js` reads: the event, the page script's token and the token of its messages to the app.
struct TotusMediaCollectorConfig: Encodable, Equatable, Sendable {
    let event: String
    let pageToken: String
    let nativeToken: String
}

enum TotusMediaScriptError: Error, Equatable {
    case missingResource(String)
    case missingPlaceholder(String)
}

/// The two scripts that find the media a page plays. `TotusMediaPage.js` runs in the page's content world, where it
/// can wrap what the page calls, and hands what it sees to `TotusMediaCollector.js` in an isolated world, the only one
/// with the message handler of `TotusMediaSniffer`. The event name and both tokens are random for each launch, so a
/// page can neither listen for the reports nor forge them.
@MainActor
final class TotusMediaScripts {
    struct Sources: Equatable {
        let page: String
        let collector: String
    }

    static let shared = TotusMediaScripts()
    nonisolated static let pageResource = "TotusMediaPage"
    nonisolated static let collectorResource = "TotusMediaCollector"
    nonisolated static let pagePlaceholder = "__TOTUS_MEDIA_PAGE_CONFIG__"
    nonisolated static let collectorPlaceholder = "__TOTUS_MEDIA_COLLECTOR_CONFIG__"

    let eventName: String
    let pageToken: String
    /// What the collector's messages carry and `TotusMediaSniffer` checks.
    let nativeToken: String
    private(set) var prefs: Prefs?
    private let loadTemplate: (String) -> String?
    private let logger: Logger
    private var cachedSources: Sources?

    /// `loadTemplate` gives the text of a script resource by name, nil when it is missing.
    init(eventName: String = TotusMediaScripts.makeEventName(),
         pageToken: String = UUID().uuidString,
         nativeToken: String = UUID().uuidString,
         prefs: Prefs? = nil,
         logger: Logger = DefaultLogger.shared,
         loadTemplate: @escaping (String) -> String? = { TotusMediaScripts.template(named: $0, in: .main) }) {
        self.eventName = eventName
        self.pageToken = pageToken
        self.nativeToken = nativeToken
        self.prefs = prefs
        self.logger = logger
        self.loadTemplate = loadTemplate
    }

    /// Called once at launch with the default profile's prefs, where the feature flag is kept.
    func configure(prefs: Prefs) {
        self.prefs = prefs
    }

    var isEnabled: Bool {
        TotusFeatureFlags(prefs: prefs).isEnabled(.mediaSniffing)
    }

    /// Adds both scripts to the web view while media sniffing is on. `UserScriptManager` calls this after it replaces
    /// a web view's user scripts.
    func injectIfNeeded(into webView: WKWebView) {
        guard isEnabled else { return }
        for script in userScripts() {
            webView.configuration.userContentController.addUserScript(script)
        }
    }

    /// Applies the switch in Settings to open tabs: the next page of each loads with or without the scripts, and the
    /// videos already found go when it was turned off.
    func settingDidChange(tabs: [Tab]) {
        for tab in tabs {
            (tab.getContentScript(name: TotusMediaSniffer.name()) as? TotusMediaSniffer)?.settingDidChange()
            tab.totusReinjectUserScripts()
        }
    }

    /// The page script and the collector, at document start in every frame; none when either cannot be built.
    func userScripts() -> [WKUserScript] {
        guard let sources = loadSources() else { return [] }
        return [
            WKUserScript(source: sources.page,
                         injectionTime: .atDocumentStart,
                         forMainFrameOnly: false,
                         in: .page),
            WKUserScript(source: sources.collector,
                         injectionTime: .atDocumentStart,
                         forMainFrameOnly: false,
                         in: .world(name: TotusMediaSniffer.handlerName)),
        ]
    }

    func makeSources() throws -> Sources {
        let page = try Self.source(template: template(Self.pageResource),
                                   placeholder: Self.pagePlaceholder,
                                   config: TotusMediaPageConfig(event: eventName, token: pageToken))
        let collector = try Self.source(template: template(Self.collectorResource),
                                        placeholder: Self.collectorPlaceholder,
                                        config: TotusMediaCollectorConfig(event: eventName,
                                                                          pageToken: pageToken,
                                                                          nativeToken: nativeToken))
        return Sources(page: page, collector: collector)
    }

    /// An event name a page cannot guess.
    nonisolated static func makeEventName() -> String {
        "totus-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    nonisolated static func template(named name: String, in bundle: Bundle) -> String? {
        guard let path = bundle.path(forResource: name, ofType: "js") else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    /// `template` with `config`, as JSON, in place of its one `placeholder`.
    nonisolated static func source(template: String, placeholder: String, config: some Encodable) throws -> String {
        let parts = template.components(separatedBy: placeholder)
        guard parts.count == 2 else {
            throw TotusMediaScriptError.missingPlaceholder(placeholder)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return parts[0] + String(decoding: try encoder.encode(config), as: UTF8.self) + parts[1]
    }

    private func template(_ resource: String) throws -> String {
        guard let template = loadTemplate(resource) else {
            throw TotusMediaScriptError.missingResource(resource)
        }
        return template
    }

    private func loadSources() -> Sources? {
        if let cachedSources { return cachedSources }
        do {
            let sources = try makeSources()
            cachedSources = sources
            return sources
        } catch {
            logger.log("Could not build the media scripts: \(error)", level: .fatal, category: .webview)
            return nil
        }
    }
}
