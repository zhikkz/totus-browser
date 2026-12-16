// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// An extension's page in the Chrome Web Store or on Firefox Add-ons, where Totus offers "Add to Totus". Nothing here
/// sends a request: the addresses are only fetched after the person taps the button.
enum TotusExtensionStoreLink: Equatable, Sendable {
    case chromeWebStore(id: String)
    case firefoxAddons(slug: String)

    /// The Chrome version the update service is told, so that it serves packages for current Chrome.
    static let chromeVersion = "131.0.0.0"

    init?(url: URL) {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "chromewebstore.google.com":
            guard parts.first == "detail", let id = parts.dropFirst().last(where: Self.isChromeID) else { return nil }
            self = .chromeWebStore(id: id)
        case "chrome.google.com":
            guard parts.starts(with: ["webstore", "detail"]),
                  let id = parts.dropFirst(2).last(where: Self.isChromeID) else { return nil }
            self = .chromeWebStore(id: id)
        case "addons.mozilla.org":
            guard let addon = parts.firstIndex(of: "addon"), addon + 1 < parts.count, addon <= 2 else { return nil }
            let slug = parts[addon + 1]
            guard !slug.isEmpty, slug.unicodeScalars.allSatisfy(Self.isSlugCharacter) else { return nil }
            self = .firefoxAddons(slug: slug)
        default:
            return nil
        }
    }

    /// The store page an installed extension came from, to look for a newer version.
    init?(source: TotusInstalledExtension.Source, storeID: String?) {
        guard let storeID else { return nil }
        switch source {
        case .chromeWebStore:
            guard Self.isChromeID(storeID) else { return nil }
            self = .chromeWebStore(id: storeID)
        case .firefoxAddons:
            guard !storeID.isEmpty, storeID.unicodeScalars.allSatisfy(Self.isSlugCharacter) else { return nil }
            self = .firefoxAddons(slug: storeID)
        case .file:
            return nil
        }
    }

    /// For the Chrome Web Store, the package itself; for Firefox Add-ons, the add-on's details, which name the file.
    var requestURL: URL? {
        switch self {
        case .chromeWebStore(let id):
            let query = "response=redirect&prodversion=\(Self.chromeVersion)&acceptformat=crx2,crx3&x=id%3D\(id)%26uc"
            return URL(string: "https://clients2.google.com/service/update2/crx?" + query)
        case .firefoxAddons(let slug):
            var components = URLComponents()
            components.scheme = "https"
            components.host = "addons.mozilla.org"
            components.path = "/api/v5/addons/addon/\(slug)/"
            return components.url
        }
    }

    var source: TotusInstalledExtension.Source {
        switch self {
        case .chromeWebStore: return .chromeWebStore
        case .firefoxAddons: return .firefoxAddons
        }
    }

    /// The Chrome extension ID or the add-on's slug.
    var storeID: String {
        switch self {
        case .chromeWebStore(let id): return id
        case .firefoxAddons(let slug): return slug
        }
    }

    /// A Chrome extension ID: 32 letters from a to p.
    static func isChromeID(_ text: String) -> Bool {
        text.unicodeScalars.count == 32 && text.unicodeScalars.allSatisfy { $0.value >= 0x61 && $0.value <= 0x70 }
    }

    private static func isSlugCharacter(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar) || "-_.{}@".unicodeScalars.contains(scalar)
    }
}

/// The file Firefox Add-ons names for an add-on's current version, with its SHA-256 to check the download against.
struct TotusFirefoxAddonFile: Equatable, Sendable {
    enum Error: Swift.Error, Equatable, Sendable {
        case unreadable
        case notFromFirefoxAddons
    }

    let url: URL
    /// Lowercase hex, or nil when the details give no SHA-256.
    let sha256: String?

    /// Reads `current_version.file` from the add-on details (API version 5).
    init(details data: Data) throws {
        let object = try? JSONSerialization.jsonObject(with: data)
        let version = (object as? [String: Any])?["current_version"] as? [String: Any]
        guard let file = version?["file"] as? [String: Any],
              let address = file["url"] as? String,
              let url = URL(string: address) else { throw Error.unreadable }
        guard url.scheme == "https", url.host?.lowercased() == "addons.mozilla.org" else {
            throw Error.notFromFirefoxAddons
        }
        self.url = url
        let hash = (file["hash"] as? String)?.lowercased()
        sha256 = hash.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst("sha256:".count)) : nil }
    }
}
