// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// What Totus reads from an extension's `manifest.json` before installing it: its background and the permissions it
/// asks for, to list what WebKit does not support.
struct TotusExtensionManifest: Equatable, Sendable {
    enum Error: Swift.Error, Equatable, Sendable {
        case notJSON
        case missingKey(String)
        case unsupportedManifestVersion(Int)
    }

    /// The background WebKit runs, chosen the way WebKit chooses it: a page over scripts over a service worker,
    /// unless `preferred_environment` names one.
    enum Background: Equatable, Sendable {
        case none
        case page(String)
        case scripts([String])
        case serviceWorker(String)
        /// `scripts` loaded into a service worker, as `preferred_environment: "service_worker"` asks.
        case serviceWorkerScripts([String])
    }

    let manifestVersion: Int
    let name: String
    let version: String
    let background: Background
    let backgroundUsesModules: Bool
    /// API permissions from `permissions` and `optional_permissions`, in order, without duplicates.
    let apiPermissions: [String]
    /// Match patterns from `host_permissions`, `optional_host_permissions` and, in manifest version 2, `permissions`.
    let hostPatterns: [String]
    /// The Firefox add-on ID, from `browser_specific_settings.gecko.id` or `applications.gecko.id`.
    let geckoID: String?

    var usesBlockingWebRequest: Bool {
        apiPermissions.contains("webRequestBlocking")
    }

    /// Comments and trailing commas are accepted, as Chrome does.
    init(data: Data) throws {
        let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])
        guard let manifest = object as? [String: Any] else { throw Error.notJSON }
        guard let manifestVersion = manifest["manifest_version"] as? Int else {
            throw Error.missingKey("manifest_version")
        }
        guard manifestVersion == 2 || manifestVersion == 3 else {
            throw Error.unsupportedManifestVersion(manifestVersion)
        }
        guard let name = manifest["name"] as? String, !name.isEmpty else { throw Error.missingKey("name") }
        guard let version = manifest["version"] as? String, !version.isEmpty else { throw Error.missingKey("version") }

        self.manifestVersion = manifestVersion
        self.name = name
        self.version = version
        let background = manifest["background"] as? [String: Any] ?? [:]
        self.background = Self.background(from: background)
        backgroundUsesModules = background["type"] as? String == "module"

        let requested = Self.strings(manifest["permissions"]) + Self.strings(manifest["optional_permissions"])
        let hosts = Self.strings(manifest["host_permissions"]) + Self.strings(manifest["optional_host_permissions"])
        apiPermissions = Self.unique(requested.filter { !Self.isMatchPattern($0) })
        hostPatterns = Self.unique((manifestVersion == 2 ? requested.filter(Self.isMatchPattern) : []) + hosts)

        let settings = manifest["browser_specific_settings"] as? [String: Any] ?? manifest["applications"] as? [String: Any]
        geckoID = (settings?["gecko"] as? [String: Any])?["id"] as? String
    }

    /// The requested API permissions that WebKit does not recognize, given what it recognized from this manifest
    /// (`WKWebExtension.requestedPermissions` and `optionalPermissions`).
    func unsupportedPermissions(recognizedByWebKit recognized: Set<String>) -> [String] {
        apiPermissions.filter { !recognized.contains($0) }
    }

    private static func background(from background: [String: Any]) -> Background {
        let page = (background["page"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let scripts = strings(background["scripts"])
        let serviceWorker = (background["service_worker"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let preferred = background["preferred_environment"] as? String
            ?? strings(background["preferred_environment"]).first { $0 == "document" || $0 == "service_worker" }

        switch preferred {
        case "document":
            if let page { return .page(page) }
            return scripts.isEmpty ? .none : .scripts(scripts)
        case "service_worker":
            if let serviceWorker { return .serviceWorker(serviceWorker) }
            return scripts.isEmpty ? .none : .serviceWorkerScripts(scripts)
        default:
            if let page { return .page(page) }
            if !scripts.isEmpty { return .scripts(scripts) }
            return serviceWorker.map { .serviceWorker($0) } ?? .none
        }
    }

    private static func isMatchPattern(_ permission: String) -> Bool {
        permission == "<all_urls>" || permission.contains("://")
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}
