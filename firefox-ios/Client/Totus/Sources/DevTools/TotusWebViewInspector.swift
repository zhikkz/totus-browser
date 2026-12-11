// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import WebKit

/// The storage areas of a page that the panel can change.
enum TotusStorageArea: String, CaseIterable, Sendable {
    case local = "localStorage"
    case session = "sessionStorage"
}

/// What a page keeps in Web Storage and IndexedDB, as read from it.
struct TotusStorageSnapshot: Decodable, Equatable, Sendable {
    struct Item: Decodable, Equatable, Hashable, Sendable {
        let key: String
        let value: String
    }

    /// Items of local or session storage, or why they could not be read.
    struct Area: Decodable, Equatable, Sendable {
        let items: [Item]?
        let error: String?
    }

    struct ObjectStore: Decodable, Equatable, Sendable {
        let name: String
        let count: Int
        /// At most `TotusWebViewInspector.recordLimit`.
        let records: [Item]
    }

    struct Database: Decodable, Equatable, Sendable {
        let name: String
        let version: Int
        let stores: [ObjectStore]
    }

    let local: Area
    let session: Area
    let indexedDB: [Database]?
    let indexedDBError: String?
}

/// The outcome of code run in the page: a value described as text, or the exception it threw.
struct TotusScriptResult: Decodable, Equatable, Sendable {
    let type: String
    let text: String
    var isError = false

    enum CodingKeys: String, CodingKey {
        case type, text
    }
}

/// What the native panel reads from and changes in a page.
@MainActor
protocol TotusPageInspecting: AnyObject {
    var url: URL? { get }
    var response: TotusDocumentResponse? { get }
    /// The page's site may receive violation reports, and the user has not agreed to open Eruda anyway.
    var needsReportConsent: Bool { get }
    func allowReports()
    func showEruda() async
    /// Eruda runs in the page, or the tab starts it on its next pages.
    func isErudaActive() async -> Bool
    /// Eruda starts on every page, so closing it holds for this tab only.
    var startsErudaOnEveryPage: Bool { get }
    func hideEruda() async
    func closeEruda() async -> TotusDevTools.CloseResult
    func reload()
    func domSource() async throws -> String
    func originalSource() async throws -> String
    func cookies() async -> [HTTPCookie]
    func save(_ cookie: HTTPCookie) async
    func delete(_ cookie: HTTPCookie) async
    func storage() async throws -> TotusStorageSnapshot
    func setItem(_ key: String, value: String?, in area: TotusStorageArea) async throws
    func run(_ code: String) async -> TotusScriptResult
}

enum TotusInspectorError: LocalizedError, Equatable {
    case noPage
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .noPage: return TotusStrings.DevTools.noPage
        case .unreadable(let reason): return reason
        }
    }
}

/// Reads a tab's page. DOM, storage and cookies are read from the app's own content world, so the page's
/// scripts cannot change what is shown; code typed by the user runs in the page's world, like a console.
@MainActor
final class TotusWebViewInspector: TotusPageInspecting {
    static let recordLimit = 50
    private static let readerWorld = WKContentWorld.defaultClient

    private weak var webView: WKWebView?
    private let devTools: TotusDevTools
    private let requests: TotusTabRequests
    private let reinjectUserScripts: () -> Void

    /// - Parameters:
    ///   - requests: sends the requests made for the page, with the proxy, cookies and cache of its profile.
    ///   - reinjectUserScripts: replaces the web view's user scripts, which takes Eruda's out when it is closed.
    init(webView: WKWebView,
         devTools: TotusDevTools,
         requests: TotusTabRequests = .shared,
         reinjectUserScripts: @escaping () -> Void = {}) {
        self.webView = webView
        self.devTools = devTools
        self.requests = requests
        self.reinjectUserScripts = reinjectUserScripts
    }

    var url: URL? {
        webView?.url
    }

    var response: TotusDocumentResponse? {
        webView.flatMap { devTools.response(for: $0) }
    }

    var needsReportConsent: Bool {
        webView.map { devTools.needsReportConsent(in: $0) } ?? false
    }

    func allowReports() {
        guard let webView else { return }
        devTools.allowReports(in: webView)
    }

    func showEruda() async {
        guard let webView else { return }
        await devTools.show(in: webView)
    }

    func isErudaActive() async -> Bool {
        guard let webView else { return false }
        if devTools.isAttached(webView) { return true }
        return await devTools.isStarted(in: webView)
    }

    var startsErudaOnEveryPage: Bool {
        devTools.settings.startsOnEveryPage
    }

    func hideEruda() async {
        guard let webView else { return }
        await devTools.hide(in: webView)
    }

    func closeEruda() async -> TotusDevTools.CloseResult {
        guard let webView else { return .notRunning }
        return await devTools.close(in: webView, reinject: reinjectUserScripts)
    }

    func reload() {
        webView?.reload()
    }

    // MARK: - Source

    func domSource() async throws -> String {
        try await call(Self.domSourceScript, in: Self.readerWorld) as? String ?? ""
    }

    /// Requests the page's address again through the tab's proxy, with its cookies and User-Agent, and returns the body
    /// as text. Cookies the response sets are kept, as when the page loads.
    func originalSource() async throws -> String {
        guard let webView, let url = webView.url else { throw TotusInspectorError.noPage }
        let context = TotusTabRequestContext(webView: webView, userAgent: await userAgent(of: webView))
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await requests.data(for: request, context: context)
        return Self.text(from: data, encodingName: response.textEncodingName)
    }

    /// What the page reports, which follows the tab's desktop or mobile mode; if it cannot be read, the tab's own
    /// User-Agent, and never one Totus composed.
    private func userAgent(of webView: WKWebView) async -> TotusRequestUserAgent {
        if let userAgent = try? await call("return navigator.userAgent;", in: Self.readerWorld) as? String {
            return .tab(customUserAgent: userAgent)
        }
        return .tab(customUserAgent: webView.customUserAgent)
    }

    static func text(from data: Data, encodingName: String?) -> String {
        if let encodingName {
            let encoding = CFStringConvertEncodingToNSStringEncoding(
                CFStringConvertIANACharSetNameToEncoding(encodingName as CFString))
            if encoding != UInt(kCFStringEncodingInvalidId),
               let text = String(data: data, encoding: String.Encoding(rawValue: encoding)) {
                return text
            }
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - Cookies

    func cookies() async -> [HTTPCookie] {
        guard let url = webView?.url else { return [] }
        return Self.cookies(await allCookies(), for: url)
    }

    func save(_ cookie: HTTPCookie) async {
        await webView?.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
    }

    func delete(_ cookie: HTTPCookie) async {
        await webView?.configuration.websiteDataStore.httpCookieStore.deleteCookie(cookie)
    }

    private func allCookies() async -> [HTTPCookie] {
        await webView?.configuration.websiteDataStore.httpCookieStore.allCookies() ?? []
    }

    /// The cookies a request to `url`'s host could carry, whatever their path, sorted by name and path.
    static func cookies(_ cookies: [HTTPCookie], for url: URL) -> [HTTPCookie] {
        guard let host = url.host?.lowercased() else { return [] }
        return cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            if domain.hasPrefix(".") {
                let suffix = String(domain.dropFirst())
                return host == suffix || host.hasSuffix(domain)
            }
            return host == domain
        }.sorted { ($0.name, $0.path) < ($1.name, $1.path) }
    }

    /// A copy of `cookie` with another value, keeping its domain, path, expiry and flags.
    static func cookie(_ cookie: HTTPCookie, withValue value: String) -> HTTPCookie? {
        var properties = cookie.properties ?? [:]
        properties[.value] = value
        if cookie.isHTTPOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }

    /// A session cookie for `url`'s host on every path, secure on HTTPS pages.
    static func newCookie(name: String, value: String, for url: URL) -> HTTPCookie? {
        guard let host = url.host, !name.isEmpty else { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: host, .path: "/"]
        if url.scheme?.lowercased() == "https" {
            properties[.secure] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }

    // MARK: - Storage

    func storage() async throws -> TotusStorageSnapshot {
        let json = try await call(Self.storageScript,
                                  arguments: ["limit": Self.recordLimit],
                                  in: Self.readerWorld) as? String
        guard let data = json?.data(using: .utf8) else {
            throw TotusInspectorError.unreadable("The page returned no storage data")
        }
        return try JSONDecoder().decode(TotusStorageSnapshot.self, from: data)
    }

    /// Sets an item, or removes it if `value` is nil.
    func setItem(_ key: String, value: String?, in area: TotusStorageArea) async throws {
        _ = try await call(
            "const storage = window[area]; if (value === null) { storage.removeItem(key); } " +
            "else { storage.setItem(key, value); } return true;",
            arguments: ["area": area.rawValue, "key": key, "value": value ?? NSNull()],
            in: Self.readerWorld)
    }

    // MARK: - Console

    /// Runs `code` once in the page's world: as an expression if it is one, otherwise as the body of an async
    /// function, so that statements, `return` and `await` work. Whether it is an expression is found out by
    /// a script that parses it without running it.
    func run(_ code: String) async -> TotusScriptResult {
        var isExpression = true
        do {
            _ = try await call(Self.parseOnlyScript(expression: code), in: .page)
        } catch {
            guard Self.isSyntaxError(error) else { return Self.result(for: error) }
            isExpression = false
        }
        do {
            return try await evaluate(isExpression ? Self.consoleScript(expression: code) : Self.consoleScript(body: code))
        } catch {
            return Self.result(for: error)
        }
    }

    private func evaluate(_ script: String) async throws -> TotusScriptResult {
        let json = try await call(script, in: .page) as? String
        guard let data = json?.data(using: .utf8) else {
            return TotusScriptResult(type: "undefined", text: "undefined")
        }
        return (try? JSONDecoder().decode(TotusScriptResult.self, from: data))
            ?? TotusScriptResult(type: "string", text: json ?? "")
    }

    /// Returns before the function holding `expression` is created, so only parsing can fail.
    static func parseOnlyScript(expression: String) -> String {
        "return true;\n(async () => (\n" + expression + "\n));"
    }

    static func consoleScript(expression: String) -> String {
        describeScript + "return __totusDescribe(await (async () => (\n" + expression + "\n))());"
    }

    static func consoleScript(body: String) -> String {
        describeScript + "return __totusDescribe(await (async () => {\n" + body + "\n})());"
    }

    static func isSyntaxError(_ error: Error) -> Bool {
        exceptionMessage(of: error)?.hasPrefix("SyntaxError") == true
    }

    static func exceptionMessage(of error: Error) -> String? {
        (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
    }

    static func result(for error: Error) -> TotusScriptResult {
        var result = TotusScriptResult(type: "error",
                                       text: exceptionMessage(of: error) ?? error.localizedDescription)
        result.isError = true
        return result
    }

    private func call(_ script: String, arguments: [String: Any] = [:], in world: WKContentWorld) async throws -> Any? {
        guard let webView else { throw TotusInspectorError.noPage }
        return try await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: world)
    }

    // MARK: - Scripts

    /// The document's markup without the elements Eruda adds.
    static let domSourceScript = """
        const root = document.documentElement;
        if (!root) { return ""; }
        const isEruda = (element) => element.classList.contains("__chobitsu-hide__") ||
            (element.shadowRoot && element.shadowRoot.querySelector(".eruda-container"));
        const added = Array.from(root.children).map((element, index) => isEruda(element) ? index : -1)
            .filter((index) => index >= 0);
        const copy = root.cloneNode(true);
        added.reverse().forEach((index) => copy.children[index].remove());
        const type = document.doctype;
        const doctype = type ? "<!DOCTYPE " + type.name + (type.publicId ? ' PUBLIC "' + type.publicId + '"' : "") +
            (type.systemId ? (type.publicId ? "" : " SYSTEM") + ' "' + type.systemId + '"' : "") + ">\\n" : "";
        return doctype + copy.outerHTML;
        """

    /// Reads local and session storage, and the first `limit` records of each IndexedDB object store.
    static let storageScript = """
        const text = (value) => {
            if (typeof value === "string") { return value; }
            try { const json = JSON.stringify(value); if (json !== undefined) { return json; } } catch (error) {}
            return String(value);
        };
        const area = (name) => {
            try {
                const storage = window[name];
                const items = [];
                for (let index = 0; index < storage.length; index++) {
                    const key = storage.key(index);
                    items.push({ key: key, value: storage.getItem(key) });
                }
                return { items: items };
            } catch (error) {
                return { error: String(error) };
            }
        };
        const request = (pending) => new Promise((resolve, reject) => {
            pending.onsuccess = () => resolve(pending.result);
            pending.onerror = () => reject(pending.error);
        });
        const result = { local: area("localStorage"), session: area("sessionStorage"), indexedDB: [] };
        try {
            for (const info of await indexedDB.databases()) {
                if (!info.name) { continue; }
                const opening = indexedDB.open(info.name);
                opening.onupgradeneeded = () => opening.transaction.abort();
                let database;
                try { database = await request(opening); } catch (error) { continue; }
                database.onversionchange = () => database.close();
                const stores = [];
                for (const name of Array.from(database.objectStoreNames)) {
                    const store = database.transaction(name, "readonly").objectStore(name);
                    const [keys, values, count] = await Promise.all([
                        request(store.getAllKeys(null, limit)), request(store.getAll(null, limit)), request(store.count())
                    ]);
                    stores.push({ name: name, count: count, records: keys.map((key, index) => ({
                        key: text(key), value: text(values[index])
                    })) });
                }
                database.close();
                result.indexedDB.push({ name: info.name, version: database.version, stores: stores });
            }
        } catch (error) {
            result.indexedDB = null;
            result.indexedDBError = String(error);
        }
        return JSON.stringify(result);
        """

    /// Describes any value as `{type, text}` JSON, the way a console prints it.
    static let describeScript = """
        const __totusDescribe = (value) => {
            const type = value === null ? "null" : Array.isArray(value) ? "array" : typeof value;
            let text;
            if (value === undefined) {
                text = "undefined";
            } else if (type === "function" || type === "symbol" || type === "bigint") {
                text = String(value);
            } else if (typeof Node === "function" && value instanceof Node) {
                text = value.outerHTML || value.nodeName;
            } else if (type === "string") {
                text = value;
            } else {
                const seen = new WeakSet();
                try {
                    text = JSON.stringify(value, (key, item) => {
                        if (typeof item === "bigint") { return String(item) + "n"; }
                        if (typeof item === "function") { return "[Function " + (item.name || "anonymous") + "]"; }
                        if (typeof Node === "function" && item instanceof Node) { return "[" + item.nodeName + "]"; }
                        if (typeof item === "object" && item !== null) {
                            if (seen.has(item)) { return "[Circular]"; }
                            seen.add(item);
                        }
                        return item;
                    }, 2);
                } catch (error) {
                    text = String(value);
                }
                if (text === undefined) { text = String(value); }
            }
            return JSON.stringify({ type: type, text: text });
        };

        """
}
