// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// A search engine that ships with Totus.
struct TotusBundledSearchEngine: Equatable {
    let engineID: String
    let name: String
    let searchTemplate: String
    let suggestTemplate: String?
    /// Drawn as the engine icon, so no logo has to be bundled or downloaded.
    let iconText: String
    let iconColor: UInt32

    static let google = TotusBundledSearchEngine(
        engineID: "google",
        name: "Google",
        searchTemplate: "https://www.google.com/search?q={searchTerms}",
        suggestTemplate: "https://www.google.com/complete/search?client=chrome&q={searchTerms}",
        iconText: "G",
        iconColor: 0x4285F4
    )

    static let bing = TotusBundledSearchEngine(
        engineID: "bing",
        name: "Bing",
        searchTemplate: "https://www.bing.com/search?q={searchTerms}",
        suggestTemplate: "https://www.bing.com/osjson.aspx?query={searchTerms}",
        iconText: "B",
        iconColor: 0x008373
    )

    static let duckDuckGo = TotusBundledSearchEngine(
        engineID: "ddg",
        name: "DuckDuckGo",
        searchTemplate: "https://duckduckgo.com/?q={searchTerms}",
        suggestTemplate: "https://duckduckgo.com/ac/?q={searchTerms}&type=list",
        iconText: "D",
        iconColor: 0xDE5833
    )

    static let baidu = TotusBundledSearchEngine(
        engineID: "baidu",
        name: "百度",
        searchTemplate: "https://www.baidu.com/s?wd={searchTerms}",
        suggestTemplate: "https://suggestion.baidu.com/su?wd={searchTerms}&action=opensearch&ie=utf-8",
        iconText: "百",
        iconColor: 0x2932E1
    )

    /// The bundled engines for a region, default engine first. Google is not reachable in mainland China.
    static func engines(forRegion region: String) -> [TotusBundledSearchEngine] {
        if region.uppercased() == "CN" {
            return [baidu, bing, duckDuckGo, google]
        }
        return [google, bing, duckDuckGo, baidu]
    }
}

/// Provides the search engines bundled with Totus instead of the Remote Settings search configuration,
/// so no engine list, icon or partner code is fetched from Mozilla.
final class TotusSearchEngineProvider: SearchEngineProvider, Sendable {
    private let localeProvider: LocaleProvider
    private let iconRenderer: @Sendable (TotusBundledSearchEngine) -> UIImage

    init(localeProvider: LocaleProvider = SystemLocaleProvider(),
         iconRenderer: @escaping @Sendable (TotusBundledSearchEngine) -> UIImage = TotusSearchEngineProvider.renderIcon) {
        self.localeProvider = localeProvider
        self.iconRenderer = iconRenderer
    }

    let preferencesVersion: SearchEngineOrderingPrefsVersion = .v2

    func getOrderedEngines(customEngines: [OpenSearchEngine],
                           engineOrderingPrefs: SearchEnginePrefs,
                           prefsMigrator: SearchEnginePreferencesMigrator,
                           completion: @escaping SearchEngineCompletion) {
        let unorderedEngines = customEngines + bundledEngines()
        let finalPrefs = prefsMigrator.migratePrefsIfNeeded(engineOrderingPrefs,
                                                            to: preferencesVersion,
                                                            availableEngines: unorderedEngines)
        let orderedEngines = TotusSearchEngineProvider.order(unorderedEngines, by: finalPrefs.engineIdentifiers)
        ensureMainThread { completion(finalPrefs, orderedEngines) }
    }

    func bundledEngines() -> [OpenSearchEngine] {
        return TotusBundledSearchEngine.engines(forRegion: localeProvider.regionCode(fallback: "US")).map { engine in
            OpenSearchEngine(engineID: engine.engineID,
                             shortName: engine.name,
                             telemetrySuffix: nil,
                             image: iconRenderer(engine),
                             searchTemplate: engine.searchTemplate,
                             suggestTemplate: engine.suggestTemplate,
                             isCustomEngine: false)
        }
    }

    /// Puts engines in the order of `identifiers`. Engines missing from the list keep their relative order
    /// at the end; identifiers without a matching engine are ignored.
    static func order(_ engines: [OpenSearchEngine], by identifiers: [String]?) -> [OpenSearchEngine] {
        guard let identifiers, !identifiers.isEmpty else { return engines }
        var remaining = engines
        var ordered: [OpenSearchEngine] = []
        for identifier in identifiers {
            guard let index = remaining.firstIndex(where: { $0.engineID == identifier }) else { continue }
            ordered.append(remaining.remove(at: index))
        }
        return ordered + remaining
    }

    @Sendable
    static func renderIcon(for engine: TotusBundledSearchEngine) -> UIImage {
        let side = CGFloat(OpenSearchEngine.UX.preferredIconSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { _ in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            UIColor(rgb: Int(engine.iconColor)).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: side * 0.22).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: side * 0.58, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let text = engine.iconText as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
        }
    }
}
