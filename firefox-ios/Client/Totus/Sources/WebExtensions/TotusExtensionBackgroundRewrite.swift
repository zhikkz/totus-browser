// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Makes an extension whose background is only a service worker run as a background page, as Totus cannot start
/// extension service workers (D16): the worker's file becomes the last of `background.scripts`, after a script that
/// gives the page the worker globals extensions call at start (`importScripts`, `skipWaiting`, `clients.claim`) and
/// after every file the worker imports with `importScripts` and string literals, in the order it imports them. When
/// the manifest has `background.scripts` too, only a preference for the service worker is dropped. iOS only runs
/// backgrounds that stop when idle, so one made to keep running (`persistent` true, or left out in manifest version 2)
/// is marked as not persistent.
enum TotusExtensionBackgroundRewrite {
    enum Error: Swift.Error, Equatable, Sendable {
        case notJSON
        /// The file is missing, or outside the extension.
        case missingFile(String)
        /// An `importScripts` call whose arguments are not all string literals naming files of the extension.
        case dynamicImport(file: String, call: String)
        case tooManyImports
    }

    struct Result: Equatable, Sendable {
        /// The new `manifest.json`.
        let manifest: Data
        /// Files to add to the extension, by path from its root.
        let addedFiles: [String: Data]
        /// The background scripts, in the order they run.
        let scripts: [String]
        /// The background was made to keep running, and now stops when idle.
        var madeNonPersistent = false
    }

    static let shimPath = "_totus/background-shim.js"
    static let maximumImports = 200

    static let shim = """
        // Added by Totus: the service worker globals a background page does not have.
        (function () {
          var scope = globalThis;
          if (typeof scope.importScripts !== "function") {
            scope.importScripts = function () {};
          }
          if (typeof scope.skipWaiting !== "function") {
            scope.skipWaiting = function () { return Promise.resolve(); };
          }
          if (typeof scope.clients !== "object" || scope.clients === null) {
            scope.clients = {
              claim: function () { return Promise.resolve(); },
              matchAll: function () { return Promise.resolve([]); }
            };
          }
        })();

        """

    /// The rewritten manifest, or nil when the background needs no change. `readFile` gives a file of the extension
    /// by its path from the root.
    static func rewrite(manifest data: Data, readFile: (String) -> Data?) throws -> Result? {
        let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])
        guard var manifest = object as? [String: Any] else { throw Error.notJSON }
        guard var background = manifest["background"] as? [String: Any] else { return nil }

        let parsed = try TotusExtensionManifest(data: data)
        let worker: String
        let scripts = strings(background["scripts"])
        switch parsed.background {
        case .serviceWorker(let path) where scripts.isEmpty:
            worker = path
        case .serviceWorker, .serviceWorkerScripts:
            background["preferred_environment"] = nil
            let madeNonPersistent = makeNonPersistent(&background, manifestVersion: parsed.manifestVersion)
            manifest["background"] = background
            return Result(manifest: try encode(manifest),
                          addedFiles: [:],
                          scripts: scripts,
                          madeNonPersistent: madeNonPersistent)
        case .page, .scripts:
            guard makeNonPersistent(&background, manifestVersion: parsed.manifestVersion) else { return nil }
            manifest["background"] = background
            return Result(manifest: try encode(manifest), addedFiles: [:], scripts: scripts, madeNonPersistent: true)
        case .none:
            return nil
        }

        guard let workerPath = normalize(worker, relativeTo: "") else { throw Error.missingFile(worker) }
        var imports: [String] = []
        if !parsed.backgroundUsesModules {
            var visiting: Set<String> = []
            try collectImports(of: workerPath, readFile: readFile, visiting: &visiting, into: &imports)
        } else if readFile(workerPath) == nil {
            throw Error.missingFile(workerPath)
        }

        let pageScripts = [shimPath] + imports + [workerPath]
        background["scripts"] = pageScripts
        background["persistent"] = false
        background["preferred_environment"] = nil
        manifest["background"] = background
        return Result(manifest: try encode(manifest), addedFiles: [shimPath: Data(shim.utf8)], scripts: pageScripts)
    }

    /// Marks a background that would keep running as not persistent; returns whether it did.
    private static func makeNonPersistent(_ background: inout [String: Any], manifestVersion: Int) -> Bool {
        let isPersistent = (background["persistent"] as? Bool) ?? (manifestVersion == 2)
        guard isPersistent else { return false }
        background["persistent"] = false
        return true
    }

    /// The files `path` imports, depth first, each once and before the file that imports it first.
    private static func collectImports(of path: String,
                                       readFile: (String) -> Data?,
                                       visiting: inout Set<String>,
                                       into imports: inout [String]) throws {
        guard let data = readFile(path), let source = String(data: data, encoding: .utf8) else {
            throw Error.missingFile(path)
        }
        visiting.insert(path)
        defer { visiting.remove(path) }
        let directory = (path as NSString).deletingLastPathComponent
        for call in importCalls(in: source) {
            guard let names = literalArguments(of: call) else {
                throw Error.dynamicImport(file: path, call: call)
            }
            for name in names {
                guard let imported = normalize(name, relativeTo: directory) else {
                    throw Error.dynamicImport(file: path, call: call)
                }
                guard !imports.contains(imported), !visiting.contains(imported) else { continue }
                try collectImports(of: imported, readFile: readFile, visiting: &visiting, into: &imports)
                imports.append(imported)
                guard imports.count <= maximumImports else { throw Error.tooManyImports }
            }
        }
    }

    /// The text between the parentheses of each `importScripts(...)` call outside comments. A `//` right after other
    /// text, as in a URL, does not start a comment.
    static func importCalls(in source: String) -> [String] {
        let withoutComments = source
            .replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)(^|\s)//.*$"#, with: "$1", options: .regularExpression)
        guard let expression = try? NSRegularExpression(pattern: #"\bimportScripts\s*\(([^)]*)\)"#) else { return [] }
        let range = NSRange(withoutComments.startIndex..., in: withoutComments)
        return expression.matches(in: withoutComments, range: range).compactMap { match in
            Range(match.range(at: 1), in: withoutComments).map { String(withoutComments[$0]) }
        }
    }

    /// The strings of a call's arguments when every one is a single- or double-quoted literal without escapes; none
    /// for a call without arguments.
    static func literalArguments(of call: String) -> [String]? {
        let arguments = call.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var names: [String] = []
        for argument in arguments {
            guard let quote = argument.first, quote == "\"" || quote == "'", argument.count >= 2,
                  argument.last == quote
            else { return nil }
            let name = String(argument.dropFirst().dropLast())
            guard !name.isEmpty, !name.contains(quote), !name.contains("\\") else { return nil }
            names.append(name)
        }
        return names
    }

    /// `name` as a path from the extension's root: relative to `directory`, or to the root when it starts with "/".
    /// nil for a URL with a scheme, a query, or a path that leaves the extension.
    static func normalize(_ name: String, relativeTo directory: String) -> String? {
        guard !name.contains(":"), !name.contains("?"), !name.contains("#") else { return nil }
        let joined = name.hasPrefix("/") ? name : directory + "/" + name
        var parts: [Substring] = []
        for part in joined.split(separator: "/") {
            switch part {
            case ".":
                continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default:
                parts.append(part)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    private static func encode(_ manifest: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { $0 as? String }
    }
}
