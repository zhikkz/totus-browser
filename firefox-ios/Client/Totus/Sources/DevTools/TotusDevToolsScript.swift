// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Builds the script that starts Eruda in a page from `TotusDevTools.js` and the bundled `eruda.min.js`.
struct TotusDevToolsScript {
    enum BuildError: Error, Equatable {
        case invalidName(String)
        case missingPlaceholder(String)
    }

    /// Options the loader reads; see `OPTIONS` in `TotusDevTools.js`.
    struct Options: Encodable, Hashable {
        /// Eruda's floating button is visible.
        var entryButton: Bool
        /// Eruda opens as soon as it starts.
        var show: Bool
        var strings: Strings
    }

    /// Text for the Totus panel inside Eruda. Eruda's own panels are in English.
    struct Strings: Encodable, Hashable {
        var panel: String
        var document: String
        var url: String
        var status: String
        var mimeType: String
        var noDocument: String
        var resources: String
        var bodiesUnavailable: String
        var type: String
        var size: String
        var time: String

        static var localized: Strings {
            typealias Text = TotusStrings.DevTools.Response
            return Strings(panel: "Totus",
                           document: Text.title,
                           url: Text.url,
                           status: Text.status,
                           mimeType: Text.mimeType,
                           noDocument: Text.missing,
                           resources: Text.resources,
                           bodiesUnavailable: Text.resourcesNote,
                           type: Text.type,
                           size: Text.size,
                           time: Text.time)
        }
    }

    static let loaderResource = "TotusDevTools"
    static let erudaResource = "eruda.min"
    static let namePlaceholder = "__TOTUS_DEVTOOLS_NAME__"
    static let optionsPlaceholder = "__TOTUS_DEVTOOLS_OPTIONS__"
    static let erudaPlaceholder = "/*__ERUDA__*/"

    let loader: String
    let eruda: String

    init(loader: String, eruda: String) {
        self.loader = loader
        self.eruda = eruda
    }

    /// Reads both scripts from the bundle; nil if either is missing.
    init?(bundle: Bundle) {
        guard let loaderURL = bundle.url(forResource: Self.loaderResource, withExtension: "js"),
              let erudaURL = bundle.url(forResource: Self.erudaResource, withExtension: "js"),
              let loader = try? String(contentsOf: loaderURL, encoding: .utf8),
              let eruda = try? String(contentsOf: erudaURL, encoding: .utf8)
        else { return nil }
        self.init(loader: loader, eruda: eruda)
    }

    /// The loader with its placeholders filled in. `name` is the window property the API is defined under; it
    /// may only hold ASCII letters, digits and underscores, since it goes into a string literal.
    func source(name: String, options: Options) throws -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        guard !name.isEmpty, name.allSatisfy({ allowed.contains($0) }) else {
            throw BuildError.invalidName(name)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let optionsJSON = String(decoding: try encoder.encode(options), as: UTF8.self)

        var source = loader
        for (placeholder, value) in [(Self.namePlaceholder, name), (Self.optionsPlaceholder, optionsJSON)] {
            guard source.components(separatedBy: placeholder).count == 2 else {
                throw BuildError.missingPlaceholder(placeholder)
            }
            source = source.replacingOccurrences(of: placeholder, with: value)
        }
        // Eruda goes in last, so that nothing inside it is taken for a placeholder.
        let parts = source.components(separatedBy: Self.erudaPlaceholder)
        guard parts.count == 2 else {
            throw BuildError.missingPlaceholder(Self.erudaPlaceholder)
        }
        return parts[0] + eruda + parts[1]
    }
}
