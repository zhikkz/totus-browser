// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusFingerprintTests: XCTestCase {
    private static let newYork = "America/New_York"
    private static let token = "probe-token"
    private static let testTemplate = "const CONFIG = __TOTUS_FINGERPRINT_CONFIG__;"
    private static let deniesLocation = TotusFingerprintSettings(geolocation: .init(mode: .deny))

    // MARK: - Settings in the script

    func testConfig_givesTheScriptOnlyTheLocation() throws {
        let settings = TotusFingerprintSettings(timeZone: Self.newYork, geolocation: .init(mode: .deny))

        let data = try JSONEncoder().encode(config(settings))

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["geolocation", "token"], "WebKit sets the time zone; the rest stays real")
    }

    func testConfig_refusesALocationOutOfRangeRatherThanGivingTheRealOne() {
        let location = TotusGeolocationSetting(mode: .fixed, latitude: 48.85, longitude: 2.35, accuracy: 20)
        var settings = TotusFingerprintSettings(geolocation: location)
        XCTAssertEqual(config(settings).geolocation,
                       .init(mode: "fixed", latitude: 48.85, longitude: 2.35, accuracy: 20))

        settings.geolocation.latitude = 91
        XCTAssertEqual(config(settings).geolocation?.mode, "deny")
        settings.geolocation.mode = .deny
        XCTAssertEqual(config(settings).geolocation?.mode, "deny")
        settings.geolocation.mode = .ask
        XCTAssertNil(config(settings).geolocation)
    }

    func testSource_putsTheConfigInPlaceOfThePlaceholder() throws {
        let empty = config(TotusFingerprintSettings())

        let source = try TotusFingerprintScript(template: Self.testTemplate).source(config: empty)

        XCTAssertEqual(source, #"const CONFIG = {"token":"token"};"#)
        XCTAssertThrowsError(try TotusFingerprintScript(template: "none").source(config: empty)) {
            XCTAssertEqual($0 as? TotusFingerprintScript.BuildError,
                           .missingPlaceholder(TotusFingerprintScript.configPlaceholder))
        }
    }

    func testBundledScript_builds() throws {
        let script = try XCTUnwrap(TotusFingerprintScript(bundle: .main))

        let source = try script.source(config: config(Self.deniesLocation))

        XCTAssertFalse(source.contains(TotusFingerprintScript.configPlaceholder))
    }

    // MARK: - Injection

    func testUserScript_isOnlyForSettingsThatAreOn() throws {
        let fingerprint = makeFingerprint()
        var settings = Self.deniesLocation

        let script = try XCTUnwrap(fingerprint.userScript(for: settings))

        XCTAssertEqual(script.injectionTime, .atDocumentStart)
        XCTAssertFalse(script.isForMainFrameOnly)
        XCTAssertTrue(script.source.contains(#""token":"token""#))
        settings.isEnabled = false
        XCTAssertNil(fingerprint.userScript(for: settings))
        XCTAssertNil(fingerprint.userScript(for: nil))
    }

    func testUserScript_withOnlyATimeZone_isNone() {
        let settings = TotusFingerprintSettings(timeZone: Self.newYork)

        XCTAssertNil(makeFingerprint().userScript(for: settings), "WebKit sets the time zone without a script")
    }

    func testUserScript_withTheFeatureOff_isNone() {
        let prefs = MockProfilePrefs()
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let fingerprint = makeFingerprint(prefs: prefs)

        XCTAssertNil(fingerprint.userScript(for: Self.deniesLocation))
    }

    func testInject_followsThePagePolicy() {
        let fingerprint = makeFingerprint()
        let webView = WKWebView()

        fingerprint.injectIfNeeded(into: webView,
                                   policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                           allowsWebRTC: true))
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)

        fingerprint.injectIfNeeded(into: webView,
                                   policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                           allowsWebRTC: true,
                                                           fingerprint: Self.deniesLocation))
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, 1)
    }

    func testPagePolicy_hasTheFingerprintOnlyWhileItIsOn() {
        var profile = TotusProfile(name: "Work", color: .blue)
        XCTAssertNil(TotusPagePolicy(profile).fingerprint)

        profile.fingerprint = TotusFingerprintSettings()
        XCTAssertEqual(TotusPagePolicy(profile).fingerprint, profile.fingerprint)

        profile.fingerprint?.isEnabled = false
        XCTAssertNil(TotusPagePolicy(profile).fingerprint)
    }

    // MARK: - Pages

    func testPage_readsTheDevicesOwnValuesForWhatTheScriptCannotKeepTheSameEverywhere() async throws {
        let settings = TotusFingerprintSettings(timeZone: Self.newYork, geolocation: .init(mode: .deny))

        let real = try await evaluate(Self.navigatorProbe, settings: nil)
        let page = try await evaluate(Self.navigatorProbe, settings: settings)

        XCTAssertFalse(real.isEmpty)
        for (key, value) in real {
            XCTAssertEqual(page[key].map { "\($0)" }, "\(value)", key)
        }
    }

    func testPage_replacedFunctionsLookLikeTheOriginals() async throws {
        let real = try await evaluate(Self.shapeProbe, settings: nil)
        let page = try await evaluate(Self.shapeProbe, settings: Self.deniesLocation)

        XCTAssertFalse(real.isEmpty)
        for (key, value) in real {
            XCTAssertEqual(page[key] as? String, value as? String, key)
        }
    }

    func testFrames_theScriptReachesBlankFramesBeforeThePageDoes() async throws {
        let page = try await evaluate(Self.framesProbe, settings: Self.deniesLocation)
        let real = try await evaluate(Self.framesProbe, settings: nil)

        for frame in ["page", "blank", "sourceBeforeLoading", "sourceAfterLoading", "fromMarkup", "nested"] {
            XCTAssertEqual(page[frame] as? Bool, true, frame)
            XCTAssertEqual(real[frame] as? Bool, false, frame)
        }
        XCTAssertEqual(page["frameGetterLooksNative"] as? Bool, true)
        XCTAssertEqual(page["frameGetterIsOfTheFrame"] as? Bool, true)
    }

    func testGeolocation_deniesOrGivesTheFixedLocation() async throws {
        let real = try await evaluate(Self.permissionProbe, settings: nil)
        let location = TotusGeolocationSetting(mode: .fixed, latitude: 48.85, longitude: 2.35, accuracy: 25)
        let denied = try await evaluate(Self.geolocationProbe, settings: Self.deniesLocation)
        let fixed = try await evaluate(Self.geolocationProbe, settings: TotusFingerprintSettings(geolocation: location))

        XCTAssertEqual(denied["code"] as? Int, 1)
        XCTAssertEqual(denied["isError"] as? Bool, true)
        XCTAssertEqual(denied["blankFrame"] as? String, "1")
        XCTAssertEqual(fixed["latitude"] as? Double, 48.85)
        XCTAssertEqual(fixed["longitude"] as? Double, 2.35)
        XCTAssertEqual(fixed["accuracy"] as? Double, 25)
        XCTAssertEqual(fixed["isPosition"] as? Bool, true)
        XCTAssertEqual(fixed["blankFrame"] as? String, "48.85")
        let realPermission = try XCTUnwrap(real["permission"] as? String)
        if ["granted", "denied", "prompt"].contains(realPermission) {
            XCTAssertEqual(denied["permission"] as? String, "denied")
            XCTAssertEqual(fixed["permission"] as? String, "granted")
        } else {
            XCTAssertEqual(denied["permission"] as? String, realPermission, "Where the query fails, it fails the same")
            XCTAssertEqual(fixed["permission"] as? String, realPermission, "Where the query fails, it fails the same")
        }
    }

    // MARK: - Helpers

    private func config(_ settings: TotusFingerprintSettings) -> TotusFingerprintScript.Config {
        TotusFingerprintScript.Config(settings: settings, token: "token")
    }

    /// With the feature on unless `prefs` say otherwise.
    private func makeFingerprint(prefs: MockProfilePrefs? = nil) -> TotusFingerprint {
        let prefs = prefs ?? MockProfilePrefs()
        if prefs.boolForKey(TotusFeatureFlags.key(for: .fingerprint)) == nil {
            prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
        }
        return TotusFingerprint(token: "token", prefs: prefs) { TotusFingerprintScript(template: Self.testTemplate) }
    }

    /// Runs `probe` in the page world of a blank page that has the fingerprint script of `settings`, or none.
    private func evaluate(_ probe: String, settings: TotusFingerprintSettings?) async throws -> [String: Any] {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let settings {
            let prefs = MockProfilePrefs()
            prefs.setBool(true, forKey: TotusFeatureFlags.key(for: .fingerprint))
            let fingerprint = TotusFingerprint(token: Self.token, prefs: prefs) { TotusFingerprintScript(bundle: .main) }
            configuration.userContentController.addUserScript(try XCTUnwrap(fingerprint.userScript(for: settings)))
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        let waiter = TotusFingerprintNavigationWaiter()
        webView.navigationDelegate = waiter
        try await waiter.wait {
            webView.loadHTMLString("<!DOCTYPE html><body></body>", baseURL: URL(string: "https://fingerprint.totus.test/"))
        }
        let body = "try {\n\(probe)\n} catch (error) {\n    return { probeError: String(error) };\n}"
        let value = try await webView.callAsyncJavaScript(body, contentWorld: .page)
        webView.navigationDelegate = nil
        let result = try XCTUnwrap(value as? [String: Any])
        if let error = result["probeError"] as? String {
            throw TotusProbeError(description: "The probe threw \(error)")
        }
        return result
    }

    /// What the script leaves as it is, so that pages, frames, workers, CSS and request headers agree.
    private static let navigatorProbe = """
        return {
            concurrency: navigator.hardwareConcurrency,
            language: navigator.language,
            languages: navigator.languages.join(),
            locale: new Intl.DateTimeFormat().resolvedOptions().locale,
            zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
            offset: new Date(Date.UTC(2026, 0, 15)).getTimezoneOffset(),
            text: new Date(Date.UTC(2026, 0, 15, 17)).toString(),
            userAgent: navigator.userAgent,
            platform: navigator.platform,
            touchPoints: navigator.maxTouchPoints,
            screen: [screen.width, screen.height, screen.colorDepth, devicePixelRatio].join(),
            canvas: (() => {
                const canvas = document.createElement("canvas");
                const context = canvas.getContext("2d");
                context.font = "16px Arial";
                context.fillText("Totus fingerprint 😃", 4, 30);
                return canvas.toDataURL();
            })(),
            gl: (() => {
                const gl = document.createElement("canvas").getContext("webgl");
                return gl ? [gl.getParameter(0x9245), gl.getParameter(0x9246)].join() : "none";
            })()
        };
        """

    /// For each replaced property: its attributes and, for each function, what a page can read of it.
    private static let shapeProbe = """
        const entries = [
            ["Function.prototype", "toString"], ["Geolocation.prototype", "getCurrentPosition"],
            ["Geolocation.prototype", "watchPosition"], ["GeolocationCoordinates.prototype", "latitude"],
            ["HTMLIFrameElement.prototype", "contentWindow"], ["HTMLIFrameElement.prototype", "contentDocument"],
            ["Node.prototype", "appendChild"], ["Element.prototype", "append"], ["Element.prototype", "innerHTML"]
        ];
        const describe = fn => fn === undefined ? "none" : [
            typeof fn, fn.name, fn.length, Function.prototype.toString.call(fn), "prototype" in fn,
            Object.getOwnPropertyNames(fn).join(), Object.getPrototypeOf(fn) === Function.prototype
        ].join("|");
        const result = {};
        for (const [path, key] of entries) {
            const owner = path.split(".").reduce((object, name) => object && object[name], window);
            const descriptor = owner && Object.getOwnPropertyDescriptor(owner, key);
            result[path + "." + key] = descriptor ? [descriptor.writable, descriptor.enumerable,
                descriptor.configurable, describe(descriptor.value), describe(descriptor.get),
                describe(descriptor.set)].join(";") : "missing";
        }
        result.newOfAMethod = (() => {
            try { new Geolocation.prototype.getCurrentPosition(); return "constructed"; }
            catch (error) { return error.name; }
        })();
        result.wrongThis = (() => {
            const getter = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, "contentWindow").get;
            try { return String(getter.call({})); }
            catch (error) { return error.name; }
        })();
        return result;
        """

    /// Whether the page and the frames it adds have the script, told by the token it answers to.
    private static let framesProbe = """
        const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
        const hasScript = scope => {
            try { return scope.Function.prototype.toString.call("\(token)") === "\(token)"; } catch (error) { return false; }
        };
        const blank = document.createElement("iframe");
        document.body.appendChild(blank);
        const source = document.createElement("iframe");
        source.srcdoc = "<p>frame</p>";
        document.body.appendChild(source);
        const sourceBeforeLoading = hasScript(source.contentWindow);
        const holder = document.createElement("div");
        document.body.appendChild(holder);
        holder.innerHTML = "<iframe></iframe>";
        const fromMarkup = hasScript(window[window.length - 1]);
        const inner = blank.contentDocument.createElement("iframe");
        blank.contentDocument.body.appendChild(inner);
        const nested = hasScript(blank.contentWindow[0]);
        const getter = Object.getOwnPropertyDescriptor(blank.contentWindow.HTMLIFrameElement.prototype, "contentWindow").get;
        const sourceLoaded = () => source.contentDocument && source.contentDocument.querySelector("p");
        for (let attempt = 0; attempt < 100 && !sourceLoaded(); attempt++) {
            await sleep(20);
        }
        return {
            page: hasScript(window),
            blank: hasScript(blank.contentWindow),
            sourceBeforeLoading,
            sourceAfterLoading: hasScript(source.contentWindow),
            fromMarkup,
            nested,
            frameGetterLooksNative: blank.contentWindow.Function.prototype.toString.call(getter).includes("[native code]"),
            frameGetterIsOfTheFrame: Object.getPrototypeOf(getter) === blank.contentWindow.Function.prototype
        };
        """

    /// What the page gets of its location, and the error code or latitude a blank frame it adds gets.
    private static let geolocationProbe = """
        const ask = geolocation => new Promise(resolve => geolocation.getCurrentPosition(
            position => resolve({
                latitude: position.coords.latitude,
                longitude: position.coords.longitude,
                accuracy: position.coords.accuracy,
                isPosition: position instanceof GeolocationPosition && position.coords instanceof GeolocationCoordinates
            }),
            error => resolve({ code: error.code, isError: error instanceof GeolocationPositionError })
        ));
        const answer = await ask(navigator.geolocation);
        const frame = document.createElement("iframe");
        document.body.appendChild(frame);
        const inFrame = await ask(frame.contentWindow.navigator.geolocation);
        answer.blankFrame = String(inFrame.code || inFrame.latitude);
        answer.permission = await (\(permissionState))();
        return answer;
        """

    private static let permissionProbe = "return { permission: await (\(permissionState))() };"

    /// The page's geolocation permission state, or the name of the error the query fails with.
    private static let permissionState = """
        async () => {
            if (!navigator.permissions) { return "none"; }
            try {
                return (await navigator.permissions.query({ name: "geolocation" })).state;
            } catch (error) {
                return error.name;
            }
        }
        """
}

private struct TotusProbeError: Error, CustomStringConvertible {
    let description: String
}

@MainActor
private final class TotusFingerprintNavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func wait(_ start: () -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            start()
        }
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
