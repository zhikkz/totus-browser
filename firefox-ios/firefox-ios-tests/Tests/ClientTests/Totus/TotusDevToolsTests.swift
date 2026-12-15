// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusDevToolsTests: XCTestCase {
    private let apiName = "_totustest"

    // MARK: - Feature flag and settings

    func testFeatureFlag_isOnByDefaultAndCanBeTurnedOff() {
        XCTAssertTrue(TotusFeatureFlags(prefs: nil).isEnabled(.developerTools))
        let prefs = MockProfilePrefs()
        XCTAssertTrue(TotusFeatureFlags(prefs: prefs).isEnabled(.developerTools))
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .developerTools))
        XCTAssertFalse(TotusFeatureFlags(prefs: prefs).isEnabled(.developerTools))
        XCTAssertFalse(TotusDevTools(prefs: prefs).isEnabled)
    }

    func testSettings_defaultsAndStoredValues() {
        let prefs = MockProfilePrefs()
        let defaults = TotusDevToolsSettings(prefs: prefs)
        XCTAssertFalse(defaults.startsOnEveryPage)
        XCTAssertTrue(defaults.showsEntryButton)
        XCTAssertFalse(defaults.allowsWebInspector)

        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.startsOnEveryPage)
        prefs.setBool(false, forKey: TotusDevToolsSettings.Keys.showsEntryButton)
        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.allowsWebInspector)
        let stored = TotusDevToolsSettings(prefs: prefs)
        XCTAssertTrue(stored.startsOnEveryPage)
        XCTAssertFalse(stored.showsEntryButton)
        XCTAssertTrue(stored.allowsWebInspector)
    }

    func testWebInspector_needsTheSwitchAndTheFeature() {
        let prefs = MockProfilePrefs()
        let devTools = TotusDevTools(prefs: prefs)
        XCTAssertFalse(devTools.allowsWebInspector)
        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.allowsWebInspector)
        XCTAssertTrue(devTools.allowsWebInspector)
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .developerTools))
        XCTAssertFalse(devTools.allowsWebInspector)
    }

    func testTabWebView_isNotInspectableByDefault() {
        let webView = WKWebView(frame: .zero)
        webView.isInspectable = TotusDevTools(prefs: MockProfilePrefs()).allowsWebInspector
        XCTAssertFalse(webView.isInspectable)
    }

    // MARK: - Document response

    func testResponse_keepsHeadersSortedAndHidesCookiesFromThePage() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/page"))
        let http = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "text/html; charset=utf-8",
            "Set-Cookie": "session=secret; HttpOnly",
            "set-cookie2": "old=1",
            "X-Frame-Options": "DENY",
        ]))
        let response = TotusDocumentResponse(response: http)
        XCTAssertEqual(response.url, "https://example.com/page")
        XCTAssertEqual(response.statusCode, 404)
        XCTAssertEqual(response.mimeType, "text/html")
        XCTAssertEqual(response.headers.map { $0.name.lowercased() },
                       ["content-type", "set-cookie", "set-cookie2", "x-frame-options"])
        XCTAssertEqual(response.pageHeaders.map { $0.name.lowercased() }, ["content-type", "x-frame-options"])

        let value = response.pageValue
        XCTAssertEqual(value["status"] as? Int, 404)
        let headers = try XCTUnwrap(value["headers"] as? [String: String])
        XCTAssertEqual(Set(headers.keys.map { $0.lowercased() }), ["content-type", "x-frame-options"])
        XCTAssertEqual(Set(headers.values), ["text/html; charset=utf-8", "DENY"])
    }

    func testResponse_withoutHTTPHasNoStatus() throws {
        let url = try XCTUnwrap(URL(string: "file:///tmp/a.txt"))
        let response = TotusDocumentResponse(response: URLResponse(
            url: url,
            mimeType: "text/plain",
            expectedContentLength: 1,
            textEncodingName: nil
        ))
        XCTAssertNil(response.statusCode)
        XCTAssertTrue(response.headers.isEmpty)
        XCTAssertTrue(response.pageValue["status"] is NSNull)
    }

    func testRecordedResponse_isKeptPerWebView() throws {
        let devTools = TotusDevTools(name: apiName, prefs: MockProfilePrefs())
        let first = WKWebView(frame: .zero)
        let second = WKWebView(frame: .zero)
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
        devTools.record(try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)),
                        for: first) {}
        XCTAssertEqual(devTools.response(for: first)?.statusCode, 200)
        XCTAssertNil(devTools.response(for: second))
    }

    func testResponse_findsWhereViolationReportsGo() {
        func response(_ headers: [String: String]) -> TotusDocumentResponse {
            TotusDocumentResponse(url: "https://example.com/",
                                  statusCode: 200,
                                  mimeType: "text/html",
                                  headers: headers.map { TotusDocumentResponse.Header(name: $0.key, value: $0.value) })
        }

        XCTAssertEqual(response(["Content-Security-Policy": "default-src 'self'; report-uri /csp https://r.example"])
            .reportDestinations, ["/csp", "https://r.example"])
        XCTAssertEqual(response(["content-security-policy-report-only": "script-src 'none'; REPORT-TO csp-group"])
            .reportDestinations, ["csp-group"])
        XCTAssertEqual(response(["Content-Security-Policy": "img-src *, style-src 'self'; report-to main"])
            .reportDestinations, ["main"])
        XCTAssertEqual(response(["Content-Security-Policy": "default-src 'self'; report-uri"]).reportDestinations, [])
        XCTAssertEqual(response(["Content-Security-Policy": "default-src 'self'"]).reportDestinations, [])
        XCTAssertEqual(response(["Reporting-Endpoints": "main=\"https://r.example\""]).reportDestinations, [])
    }

    func testWithoutFragment() {
        XCTAssertEqual(TotusDevTools.withoutFragment("https://a.test/b?c#d"), "https://a.test/b?c")
        XCTAssertEqual(TotusDevTools.withoutFragment("https://a.test/"), "https://a.test/")
    }

    // MARK: - Script

    func testScript_fillsInThePlaceholders() throws {
        let script = TotusDevToolsScript(
            loader: "var NAME = \"__TOTUS_DEVTOOLS_NAME__\"; var OPTIONS = __TOTUS_DEVTOOLS_OPTIONS__; /*__ERUDA__*/",
            eruda: "eruda($&, \"__TOTUS_DEVTOOLS_NAME__\")")
        let options = TotusDevToolsScript.Options(entryButton: false, show: true, strings: .localized)
        let source = try script.source(name: apiName, options: options)
        XCTAssertTrue(source.hasPrefix("var NAME = \"\(apiName)\"; var OPTIONS = {"))
        XCTAssertTrue(source.contains("\"entryButton\":false"))
        XCTAssertTrue(source.contains("\"show\":true"))
        XCTAssertTrue(source.hasSuffix("; eruda($&, \"__TOTUS_DEVTOOLS_NAME__\")"))
    }

    func testScript_refusesBadNamesAndMissingPlaceholders() {
        let options = TotusDevToolsScript.Options(entryButton: true, show: false, strings: .localized)
        let script = TotusDevToolsScript(loader: "\"__TOTUS_DEVTOOLS_NAME__\" __TOTUS_DEVTOOLS_OPTIONS__", eruda: "")
        XCTAssertThrowsError(try script.source(name: "a\"b", options: options)) { error in
            XCTAssertEqual(error as? TotusDevToolsScript.BuildError, .invalidName("a\"b"))
        }
        XCTAssertThrowsError(try script.source(name: "", options: options))
        XCTAssertThrowsError(try script.source(name: apiName, options: options)) { error in
            XCTAssertEqual(error as? TotusDevToolsScript.BuildError, .missingPlaceholder("/*__ERUDA__*/"))
        }
    }

    func testScript_isBundled() throws {
        let script = try XCTUnwrap(TotusDevToolsScript(bundle: .main))
        let options = TotusDevToolsScript.Options(entryButton: true, show: false, strings: .localized)
        let source = try script.source(name: apiName, options: options)
        XCTAssertTrue(source.contains("eruda v3.4.3"))
        XCTAssertFalse(source.contains("cdn.jsdelivr.net"))
        XCTAssertFalse(source.contains(TotusDevToolsScript.namePlaceholder))
    }

    func testRandomName_isAValidUniqueIdentifier() {
        let first = TotusDevTools.randomName()
        XCTAssertEqual(first.count, 25)
        XCTAssertTrue(first.hasPrefix("_"))
        XCTAssertNotNil(first.range(of: "^_[a-z0-9]+$", options: .regularExpression))
        XCTAssertNotEqual(first, TotusDevTools.randomName())
    }

    // MARK: - Injection

    func testInjection_followsTheSettingsAndTheFeature() {
        let prefs = MockProfilePrefs()
        let devTools = TotusDevTools(name: apiName, prefs: prefs)
        let webView = WKWebView(frame: .zero)
        XCTAssertFalse(devTools.shouldInject(into: webView))
        devTools.injectIfNeeded(into: webView)
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)

        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.startsOnEveryPage)
        XCTAssertTrue(devTools.shouldInject(into: webView))
        devTools.injectIfNeeded(into: webView)
        let scripts = webView.configuration.userContentController.userScripts
        XCTAssertEqual(scripts.count, 1)
        XCTAssertEqual(scripts.first?.injectionTime, .atDocumentStart)
        XCTAssertEqual(scripts.first?.isForMainFrameOnly, true)

        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .developerTools))
        XCTAssertFalse(devTools.shouldInject(into: webView))
    }

    func testUserScriptManager_addsEruda_onlyWhenItShouldStart() {
        let webView = WKWebView(frame: .zero)
        UserScriptManager.shared.injectUserScriptsIntoWebView(
            webView,
            nightMode: false,
            noImageMode: false,
            backgroundAudio: false,
            isProxyEnabled: false
        )
        let sources = webView.configuration.userContentController.userScripts.map(\.source)
        XCTAssertFalse(sources.contains { $0.contains(TotusDevTools.shared.name) })
    }

    // MARK: - Pages

    func testEruda_startsWithThePage_onAStrictCSPPage() async throws {
        let prefs = MockProfilePrefs()
        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.startsOnEveryPage)
        let devTools = TotusDevTools(name: apiName, prefs: prefs)
        let webView = makeWebView()
        devTools.injectIfNeeded(into: webView)
        try await load(Self.page(csp: "style-src 'self'; font-src 'self'"), in: webView)

        let started = await waitUntilStarted(devTools, in: webView)
        XCTAssertTrue(started)
        let shown = await devTools.show(in: webView)
        XCTAssertTrue(shown)
        let state = try await pageState(in: webView)
        XCTAssertEqual(state["windowEruda"] as? String, "undefined")
        XCTAssertEqual(state["hasHost"] as? Bool, true)
        XCTAssertEqual(state["consoleDisplay"] as? String, "block")
        XCTAssertEqual(state["logShown"] as? Bool, true)
        XCTAssertEqual(state["storageKeys"] as? [String], ["site"])
        XCTAssertEqual(state["nameEnumerable"] as? Bool, false)
        // Printed for the milestone report: WebKit's policy reports for Eruda's own styles.
        print("TOTUS-CSP-VIOLATIONS \(state["violations"] ?? "?") \(state["violationKinds"] ?? "")")
    }

    func testEruda_startsOnDemand_andStaysWithTheTab() async throws {
        let devTools = TotusDevTools(name: apiName, prefs: MockProfilePrefs())
        let webView = makeWebView()
        try await load(Self.page(csp: nil), in: webView)
        let startedBefore = await devTools.isStarted(in: webView)
        XCTAssertFalse(startedBefore)

        let shown = await devTools.show(in: webView)
        XCTAssertTrue(shown)
        let startedAfter = await devTools.isStarted(in: webView)
        XCTAssertTrue(startedAfter)
        XCTAssertTrue(devTools.isAttached(webView))
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, 1)

        try await load(Self.page(csp: nil), in: webView)
        let startedOnNextPage = await waitUntilStarted(devTools, in: webView)
        XCTAssertTrue(startedOnNextPage)
        // Eruda adds console entries to its view only while it is shown.
        let shownOnNextPage = await devTools.show(in: webView)
        XCTAssertTrue(shownOnNextPage)
        let state = try await pageState(in: webView)
        XCTAssertEqual(state["logShown"] as? Bool, true)
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, 1)
    }

    func testEruda_waitsForConsent_onAPageThatSendsViolationReports() async throws {
        let prefs = MockProfilePrefs()
        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.startsOnEveryPage)
        let devTools = TotusDevTools(name: apiName, prefs: prefs)
        let server = try TotusLocalHTTPServer()
        try await server.start()
        defer { server.stop() }
        let reporting = ["Content-Security-Policy": "img-src *; report-uri /csp"]
        server.setPage(.init(body: Self.page(csp: nil), headers: reporting), at: "/reports")
        server.setPage(.init(body: Self.page(csp: nil)), at: "/quiet")
        let webView = makeWebView()
        devTools.injectIfNeeded(into: webView)
        let waiter = NavigationWaiter()
        waiter.onResponse = { webView, response in
            devTools.record(response.response, for: webView) {
                webView.configuration.userContentController.removeAllUserScripts()
                devTools.injectIfNeeded(into: webView)
            }
        }

        try await load(server.url("/reports"), in: webView, waiter: waiter)
        XCTAssertTrue(devTools.needsReportConsent(in: webView))
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)
        let startedWithThePage = await devTools.isStarted(in: webView)
        XCTAssertFalse(startedWithThePage)
        let shownWithoutConsent = await devTools.show(in: webView)
        XCTAssertFalse(shownWithoutConsent)
        XCTAssertFalse(devTools.isAttached(webView))

        devTools.allowReports(in: webView)
        XCTAssertFalse(devTools.needsReportConsent(in: webView))
        let shown = await devTools.show(in: webView)
        XCTAssertTrue(shown)

        try await load(server.url("/quiet"), in: webView, waiter: waiter)
        let startedOnAQuietPage = await waitUntilStarted(devTools, in: webView)
        XCTAssertTrue(startedOnAQuietPage)

        try await load(server.url("/reports"), in: webView, waiter: waiter)
        XCTAssertTrue(devTools.needsReportConsent(in: webView))
        let startedAgain = await devTools.isStarted(in: webView)
        XCTAssertFalse(startedAgain)
    }

    func testEruda_closes_putsBackWhatItReplaced_andTheTabStopsStartingIt() async throws {
        let prefs = MockProfilePrefs()
        prefs.setBool(false, forKey: TotusDevToolsSettings.Keys.showsEntryButton)
        let devTools = TotusDevTools(name: apiName, prefs: prefs)
        let webView = makeWebView()
        try await load(Self.page(csp: nil), in: webView)
        _ = try await webView.callAsyncJavaScript(
            "window.saved = \(Self.replacedGlobals); return true;",
            contentWorld: .page)
        let shown = await devTools.show(in: webView)
        XCTAssertTrue(shown)
        await devTools.hide(in: webView)
        let hidden = try await pageState(in: webView, waitsForConsole: false)
        XCTAssertEqual(hidden["hasHost"] as? Bool, true)

        var reinjected = 0
        let result = await devTools.close(in: webView) {
            reinjected += 1
            webView.configuration.userContentController.removeAllUserScripts()
            devTools.injectIfNeeded(into: webView)
        }

        XCTAssertEqual(result, .removed)
        XCTAssertEqual(reinjected, 1)
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)
        XCTAssertFalse(devTools.isAttached(webView))
        XCTAssertTrue(devTools.isClosed(webView))
        let value = try await webView.callAsyncJavaScript(
            """
            const current = \(Self.replacedGlobals);
            return {
                restored: current.every((value, index) => value === window.saved[index]),
                hasAPI: Object.getOwnPropertyNames(window).includes(name),
                hosts: Array.from(document.documentElement.children).filter((element) => element.shadowRoot).length
            };
            """,
            arguments: ["name": apiName],
            contentWorld: .page)
        let state = try XCTUnwrap(value as? [String: Any])
        XCTAssertEqual(state["restored"] as? Bool, true)
        XCTAssertEqual(state["hasAPI"] as? Bool, false)
        XCTAssertEqual(state["hosts"] as? Int, 0)
        let closedAgain = await devTools.close(in: webView) {}
        XCTAssertEqual(closedAgain, .notRunning)

        try await load(Self.page(csp: nil), in: webView)
        let startedOnNextPage = await devTools.isStarted(in: webView)
        XCTAssertFalse(startedOnNextPage)

        let shownAgain = await devTools.show(in: webView)
        XCTAssertTrue(shownAgain)
        XCTAssertTrue(devTools.isAttached(webView))
        XCTAssertFalse(devTools.isClosed(webView))
    }

    func testEruda_closedInATab_staysClosedThere_whenItStartsOnEveryPage() async throws {
        let prefs = MockProfilePrefs()
        prefs.setBool(true, forKey: TotusDevToolsSettings.Keys.startsOnEveryPage)
        let devTools = TotusDevTools(name: apiName, prefs: prefs)
        let closedTab = makeWebView()
        let otherTab = makeWebView()
        devTools.injectIfNeeded(into: closedTab)
        devTools.injectIfNeeded(into: otherTab)
        try await load(Self.page(csp: nil), in: closedTab)

        let result = await devTools.close(in: closedTab) {
            closedTab.configuration.userContentController.removeAllUserScripts()
            devTools.injectIfNeeded(into: closedTab)
        }

        XCTAssertEqual(result, .removed)
        XCTAssertFalse(devTools.shouldInject(into: closedTab))
        XCTAssertTrue(devTools.shouldInject(into: otherTab))
        try await load(Self.page(csp: nil), in: closedTab)
        let startedInClosedTab = await devTools.isStarted(in: closedTab)
        XCTAssertFalse(startedInClosedTab)
        try await load(Self.page(csp: nil), in: otherTab)
        let startedInOtherTab = await waitUntilStarted(devTools, in: otherTab)
        XCTAssertTrue(startedInOtherTab)
    }

    func testCloseResult_readsWhatThePageReturned() {
        XCTAssertEqual(TotusDevTools.closeResult(from: nil), .notRunning)
        XCTAssertEqual(TotusDevTools.closeResult(from: NSNull()), .notRunning)
        XCTAssertEqual(TotusDevTools.closeResult(from: ["clean": true, "leftovers": [String]()]), .removed)
        XCTAssertEqual(TotusDevTools.closeResult(from: ["clean": false, "leftovers": ["fetch"]]), .leftovers(["fetch"]))
        XCTAssertEqual(TotusDevTools.closeResult(from: "unexpected"), .leftovers(["unexpected"]))
    }

    // MARK: - Inspector

    func testInspector_readsAndChangesStorage() async throws {
        let webView = makeWebView()
        try await load(Self.page(csp: nil), in: webView)
        _ = try await webView.callAsyncJavaScript("""
            sessionStorage.setItem("tab", "1");
            await new Promise((resolve) => {
                const opening = indexedDB.open("db", 2);
                opening.onupgradeneeded = () => {
                    const store = opening.result.createObjectStore("things");
                    store.put({ a: 1 }, "first");
                };
                opening.onsuccess = () => { opening.result.close(); resolve(); };
            });
            return true;
            """, contentWorld: .page)
        let inspector = TotusWebViewInspector(webView: webView, devTools: TotusDevTools(name: apiName, prefs: nil))

        let snapshot = try await inspector.storage()
        XCTAssertEqual(snapshot.local.items, [.init(key: "site", value: "1")])
        XCTAssertEqual(snapshot.session.items, [.init(key: "tab", value: "1")])
        let database = try XCTUnwrap(snapshot.indexedDB?.first)
        XCTAssertEqual(database.name, "db")
        XCTAssertEqual(database.version, 2)
        XCTAssertEqual(database.stores.first?.name, "things")
        XCTAssertEqual(database.stores.first?.count, 1)
        XCTAssertEqual(database.stores.first?.records, [.init(key: "first", value: "{\"a\":1}")])

        try await inspector.setItem("site", value: "2", in: .local)
        try await inspector.setItem("tab", value: nil, in: .session)
        let changed = try await inspector.storage()
        XCTAssertEqual(changed.local.items, [.init(key: "site", value: "2")])
        XCTAssertEqual(changed.session.items, [])
    }

    func testInspector_runsExpressionsAndStatementsOnce() async throws {
        let webView = makeWebView()
        try await load(Self.page(csp: "script-src 'self' 'unsafe-inline'"), in: webView)
        let inspector = TotusWebViewInspector(webView: webView, devTools: TotusDevTools(name: apiName, prefs: nil))

        let title = await inspector.run("document.title")
        XCTAssertEqual(title, TotusScriptResult(type: "string", text: "Totus test"))
        let object = await inspector.run("({ list: [1, 2] })")
        XCTAssertEqual(object.type, "object")
        XCTAssertTrue(object.text.contains("\"list\""))
        let statements = await inspector.run("let x = 2;\nreturn x * 3;")
        XCTAssertEqual(statements, TotusScriptResult(type: "number", text: "6"))
        let awaited = await inspector.run("await Promise.resolve(5)")
        XCTAssertEqual(awaited.text, "5")
        let undefinedValue = await inspector.run("void 0")
        XCTAssertEqual(undefinedValue.type, "undefined")

        let counted = await inspector.run("window.runs = (window.runs || 0) + 1; JSON.parse('{')")
        XCTAssertTrue(counted.isError)
        XCTAssertTrue(counted.text.contains("SyntaxError"))
        let runs = await inspector.run("window.runs")
        XCTAssertEqual(runs.text, "1")

        let thrown = await inspector.run("throw new Error('boom')")
        XCTAssertTrue(thrown.isError)
        XCTAssertTrue(thrown.text.contains("boom"))
    }

    func testInspector_domSourceLeavesOutEruda() async throws {
        let devTools = TotusDevTools(name: apiName, prefs: MockProfilePrefs())
        let webView = makeWebView()
        try await load(Self.page(csp: nil), in: webView)
        await devTools.show(in: webView)
        let inspector = TotusWebViewInspector(webView: webView, devTools: devTools)
        let source = try await inspector.domSource()
        XCTAssertTrue(source.hasPrefix("<!DOCTYPE html>\n<html"))
        XCTAssertTrue(source.contains("<p>page text</p>"))
        XCTAssertFalse(source.contains("__chobitsu-hide__"))
        XCTAssertFalse(source.contains("all: initial"))
    }

    func testInspector_seesHttpOnlyCookiesAndEditsThem() async throws {
        let webView = makeWebView()
        try await load(Self.page(csp: nil), in: webView)
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let hidden = try XCTUnwrap(HTTPCookie(properties: [
            .name: "hidden", .value: "1", .domain: "totus.test", .path: "/", HTTPCookiePropertyKey("HttpOnly"): "TRUE",
        ]))
        let other = try XCTUnwrap(HTTPCookie(properties: [.name: "other", .value: "1", .domain: "other.test", .path: "/"]))
        await store.setCookie(hidden)
        await store.setCookie(other)
        let inspector = TotusWebViewInspector(webView: webView, devTools: TotusDevTools(name: apiName, prefs: nil))

        let cookies = await inspector.cookies()
        XCTAssertEqual(cookies.map(\.name), ["hidden"])
        XCTAssertEqual(cookies.first?.isHTTPOnly, true)
        let pageCookies = try await webView.callAsyncJavaScript("return document.cookie;", contentWorld: .page) as? String
        XCTAssertFalse(pageCookies?.contains("hidden") ?? true)

        let edited = try XCTUnwrap(TotusWebViewInspector.cookie(try XCTUnwrap(cookies.first), withValue: "2"))
        XCTAssertTrue(edited.isHTTPOnly)
        await inspector.save(edited)
        let saved = await inspector.cookies()
        XCTAssertEqual(saved.first?.value, "2")
        await inspector.delete(edited)
        let deleted = await inspector.cookies()
        XCTAssertTrue(deleted.isEmpty)
    }

    // MARK: - Inspector helpers

    func testCookieFilter_keepsTheHostAndItsParentDomainsOnEveryPath() throws {
        let url = try XCTUnwrap(URL(string: "http://www.example.com/app/page"))
        let cookies = try [
            ("host", "www.example.com", "/", false),
            ("parent", ".example.com", "/", false),
            ("path", ".example.com", "/app", false),
            ("otherPath", ".example.com", "/other", false),
            ("secure", "www.example.com", "/", true),
            ("sibling", "api.example.com", "/", false),
            ("lookalike", ".ample.com", "/", false),
        ].map { name, domain, path, secure -> HTTPCookie in
            var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v", .domain: domain, .path: path]
            if secure { properties[.secure] = "TRUE" }
            return try XCTUnwrap(HTTPCookie(properties: properties))
        }
        XCTAssertEqual(TotusWebViewInspector.cookies(cookies, for: url).map(\.name),
                       ["host", "otherPath", "parent", "path", "secure"])
    }

    func testNewCookie_isSecureOnHTTPS() throws {
        let secureURL = try XCTUnwrap(URL(string: "https://x.test/p"))
        let secure = try XCTUnwrap(TotusWebViewInspector.newCookie(name: "a", value: "b", for: secureURL))
        XCTAssertEqual(secure.domain, "x.test")
        XCTAssertEqual(secure.path, "/")
        XCTAssertTrue(secure.isSecure)
        XCTAssertTrue(secure.isSessionOnly)
        let plainURL = try XCTUnwrap(URL(string: "http://x.test/"))
        let plain = try XCTUnwrap(TotusWebViewInspector.newCookie(name: "a", value: "b", for: plainURL))
        XCTAssertFalse(plain.isSecure)
        XCTAssertNil(TotusWebViewInspector.newCookie(name: "", value: "b", for: plainURL))
    }

    func testText_usesTheResponseEncoding() {
        let gbk = Data([0xC4, 0xE3, 0xBA, 0xC3])
        XCTAssertEqual(TotusWebViewInspector.text(from: gbk, encodingName: "gbk"), "你好")
        XCTAssertEqual(TotusWebViewInspector.text(from: Data("héllo".utf8), encodingName: nil), "héllo")
        XCTAssertEqual(TotusWebViewInspector.text(from: Data("x".utf8), encodingName: "not-a-charset"), "x")
    }

    func testScriptErrors_areDescribed() {
        let syntax = NSError(
            domain: WKError.errorDomain,
            code: WKError.javaScriptExceptionOccurred.rawValue,
            userInfo: ["WKJavaScriptExceptionMessage": "SyntaxError: Unexpected token"]
        )
        XCTAssertTrue(TotusWebViewInspector.isSyntaxError(syntax))
        let result = TotusWebViewInspector.result(for: syntax)
        XCTAssertTrue(result.isError)
        XCTAssertEqual(result.text, "SyntaxError: Unexpected token")
        XCTAssertFalse(TotusWebViewInspector.isSyntaxError(NSError(domain: "x", code: 1)))
    }

    func testCookieSummary() throws {
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "a", .value: "b", .domain: "x.test", .path: "/", .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE", .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax,
        ]))
        XCTAssertEqual(TotusCookiesView.summary(of: cookie), "x.test/ · HttpOnly · Secure · SameSite=lax")
    }

    // MARK: - Helpers

    /// Page globals Eruda replaces while it runs.
    private static let replacedGlobals =
        "[console.log, console.error, window.fetch, XMLHttpRequest.prototype.open, XMLHttpRequest.prototype.send]"

    private static func page(csp: String?) -> String {
        let policy = csp.map { "<meta http-equiv=\"Content-Security-Policy\" content=\"\($0)\">" } ?? ""
        return """
            <!DOCTYPE html><html><head>\(policy)<title>Totus test</title>
            <script>
            window.violations = [];
            document.addEventListener("securitypolicyviolation", (event) => {
                window.violations.push(event.effectiveDirective);
            });
            localStorage.setItem("site", "1");
            console.log("early-log-marker");
            </script></head><body><p>page text</p></body></html>
            """
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
    }

    private func load(_ url: URL, in webView: WKWebView, waiter: NavigationWaiter) async throws {
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.load(URLRequest(url: url))
        }
        webView.navigationDelegate = nil
    }

    private func load(_ html: String, in webView: WKWebView) async throws {
        let waiter = NavigationWaiter()
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.loadHTMLString(html, baseURL: URL(string: "https://totus.test/"))
        }
        webView.navigationDelegate = nil
    }

    /// What the page and Eruda look like, read in the page's world. Unless `waitsForConsole` is false, waits up to
    /// 10 seconds for Eruda's console to show the page's early output, as a slow run takes longer to lay it out.
    private func pageState(in webView: WKWebView, waitsForConsole: Bool = true) async throws -> [String: Any] {
        let script = """
            const deadline = Date.now() + (waitsForConsole ? 10000 : 0);
            let host, root, console;
            do {
                await new Promise((resolve) => setTimeout(resolve, 300));
                host = Array.from(document.documentElement.children)
                    .find((element) => element.shadowRoot && element.shadowRoot.querySelector(".eruda-dev-tools"));
                root = host ? host.shadowRoot : null;
                console = root ? root.querySelector(".eruda-console") : null;
            } while (Date.now() < deadline
                && !(console && getComputedStyle(console).display === "block"
                    && root.textContent.includes("early-log-marker")));
            const kinds = {};
            window.violations.forEach((kind) => { kinds[kind] = (kinds[kind] || 0) + 1; });
            return {
                windowEruda: typeof window.eruda,
                hasHost: !!host,
                consoleDisplay: console ? getComputedStyle(console).display : "missing",
                logShown: root ? root.textContent.includes("early-log-marker") : false,
                storageKeys: Object.keys(localStorage),
                nameEnumerable: Object.keys(window).includes(name),
                violations: window.violations.length,
                violationKinds: JSON.stringify(kinds)
            };
            """
        let value = try await webView.callAsyncJavaScript(
            script,
            arguments: ["name": apiName, "waitsForConsole": waitsForConsole],
            contentWorld: .page)
        return try XCTUnwrap(value as? [String: Any])
    }

    /// Waits up to 10 seconds for Eruda to start with the page in `webView`.
    private func waitUntilStarted(_ devTools: TotusDevTools, in webView: WKWebView) async -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if await devTools.isStarted(in: webView) { return true }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return false
    }
}

@MainActor
private final class NavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    /// Called with each main frame response before the page loads, as the browser records it.
    var onResponse: ((WKWebView, WKNavigationResponse) -> Void)?

    func wait(_ start: () -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            start()
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            onResponse?(webView, navigationResponse)
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
