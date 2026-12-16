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

    // MARK: - Settings in the script

    func testConfig_givesTheScriptOnlyTheSeedTheNoiseSwitchAndTheLocation() throws {
        let settings = TotusFingerprintSettings(templateID: "ipad-pro-11-m4", seed: 7, timeZone: Self.newYork)

        let config = config(settings)

        XCTAssertEqual(config.seed, 7)
        XCTAssertTrue(config.noise)
        XCTAssertNil(config.geolocation)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["noise", "seed", "token"], "WebKit sets the time zone; the rest stays real")
    }

    func testConfig_refusesALocationOutOfRangeRatherThanGivingTheRealOne() {
        var settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 1)
        settings.geolocation = TotusGeolocationSetting(mode: .fixed, latitude: 48.85, longitude: 2.35, accuracy: 20)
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
        let script = TotusFingerprintScript(template: Self.testTemplate)

        let source = try script.source(config: config(TotusFingerprintSettings(templateID: "iphone-16", seed: 9)))

        XCTAssertEqual(source, #"const CONFIG = {"noise":true,"seed":9,"token":"token"};"#)
        let empty = config(TotusFingerprintSettings(templateID: "", seed: 0))
        XCTAssertThrowsError(try TotusFingerprintScript(template: "none").source(config: empty)) {
            XCTAssertEqual($0 as? TotusFingerprintScript.BuildError,
                           .missingPlaceholder(TotusFingerprintScript.configPlaceholder))
        }
    }

    func testBundledScript_builds() throws {
        let script = try XCTUnwrap(TotusFingerprintScript(bundle: .main))

        let source = try script.source(config: config(TotusFingerprintSettings(templateID: "iphone-16", seed: 1)))

        XCTAssertFalse(source.contains(TotusFingerprintScript.configPlaceholder))
    }

    // MARK: - Injection

    func testUserScript_isOnlyForSettingsThatAreOn() throws {
        let fingerprint = makeFingerprint()
        var settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 3)

        let script = try XCTUnwrap(fingerprint.userScript(for: settings))

        XCTAssertEqual(script.injectionTime, .atDocumentStart)
        XCTAssertFalse(script.isForMainFrameOnly)
        XCTAssertTrue(script.source.contains(#""token":"token""#))
        settings.isEnabled = false
        XCTAssertNil(fingerprint.userScript(for: settings))
        XCTAssertNil(fingerprint.userScript(for: nil))
    }

    func testUserScript_withoutNoiseOrALocation_isNone() throws {
        let fingerprint = makeFingerprint()
        var settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 3, timeZone: Self.newYork, addsNoise: false)

        XCTAssertNil(fingerprint.userScript(for: settings), "WebKit sets the time zone without a script")
        settings.geolocation.mode = .deny
        let script = try XCTUnwrap(fingerprint.userScript(for: settings))
        XCTAssertTrue(script.source.contains(#""noise":false"#))
    }

    func testUserScript_withTheFeatureOff_isNone() {
        let prefs = MockProfilePrefs()
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .fingerprint))
        let fingerprint = makeFingerprint(prefs: prefs)

        XCTAssertNil(fingerprint.userScript(for: TotusFingerprintSettings(templateID: "iphone-16", seed: 3)))
    }

    func testInject_followsThePagePolicy() {
        let fingerprint = makeFingerprint()
        let webView = WKWebView()
        let settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 3)

        fingerprint.injectIfNeeded(into: webView,
                                   policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                           allowsWebRTC: true,
                                                           usesProxy: false))
        XCTAssertTrue(webView.configuration.userContentController.userScripts.isEmpty)

        fingerprint.injectIfNeeded(into: webView,
                                   policy: TotusPagePolicy(warnsOfFraudulentWebsites: true,
                                                           allowsWebRTC: true,
                                                           usesProxy: false,
                                                           fingerprint: settings))
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, 1)
    }

    func testPagePolicy_hasTheFingerprintOnlyWhileItIsOn() {
        var profile = TotusProfile(name: "Work", color: .blue)
        XCTAssertNil(TotusPagePolicy(profile).fingerprint)

        profile.fingerprint = TotusFingerprintSettings(templateID: "iphone-16", seed: 1)
        XCTAssertEqual(TotusPagePolicy(profile).fingerprint, profile.fingerprint)

        profile.fingerprint?.isEnabled = false
        XCTAssertNil(TotusPagePolicy(profile).fingerprint)
    }

    // MARK: - Pages

    func testPage_readsTheDevicesOwnValuesForWhatTheScriptCannotKeepTheSameEverywhere() async throws {
        let settings = TotusFingerprintSettings(templateID: "ipad-pro-11-m4",
                                                seed: 1,
                                                timeZone: Self.newYork,
                                                geolocation: TotusGeolocationSetting(mode: .deny))

        let real = try await evaluate(Self.navigatorProbe, settings: nil)
        let page = try await evaluate(Self.navigatorProbe, settings: settings)

        XCTAssertFalse(real.isEmpty)
        for (key, value) in real {
            XCTAssertEqual(page[key].map { "\($0)" }, "\(value)", key)
        }
    }

    func testPage_replacedFunctionsLookLikeTheOriginals() async throws {
        let settings = TotusFingerprintSettings(templateID: "ipad-pro-11-m4",
                                                seed: 1,
                                                geolocation: TotusGeolocationSetting(mode: .deny))

        let real = try await evaluate(Self.shapeProbe, settings: nil)
        let page = try await evaluate(Self.shapeProbe, settings: settings)

        XCTAssertFalse(real.isEmpty)
        for (key, value) in real {
            XCTAssertEqual(page[key] as? String, value as? String, key)
        }
    }

    func testCanvas_isTheSameInAProfileAndDiffersBetweenProfiles() async throws {
        let profile = TotusFingerprintSettings(templateID: "iphone-16", seed: 11)
        let otherProfile = TotusFingerprintSettings(templateID: "iphone-16", seed: 12)

        let real = try await evaluate(Self.canvasProbe, settings: nil)
        let firstVisit = try await evaluate(Self.canvasProbe, settings: profile)
        let secondVisit = try await evaluate(Self.canvasProbe, settings: profile)
        let other = try await evaluate(Self.canvasProbe, settings: otherProfile)

        let image = try XCTUnwrap(firstVisit["image"] as? String)
        XCTAssertEqual(image, secondVisit["image"] as? String)
        XCTAssertNotEqual(image, other["image"] as? String)
        XCTAssertNotEqual(image, real["image"] as? String)
        XCTAssertNotEqual(firstVisit["pixels"] as? String, real["pixels"] as? String)
        XCTAssertEqual(firstVisit["pixels"] as? String, secondVisit["pixels"] as? String)
        XCTAssertEqual(firstVisit["partMatchesWhole"] as? Bool, true)
        XCTAssertEqual(firstVisit["plainAreaIsAsDrawn"] as? Bool, true)
        XCTAssertEqual(real["plainAreaIsAsDrawn"] as? Bool, true)
        XCTAssertGreaterThan(firstVisit["blobSize"] as? Int ?? 0, 0)
    }

    func testCanvasWebGLAndAudio_withoutNoise_readTheRealValues() async throws {
        let settings = TotusFingerprintSettings(templateID: "iphone-16",
                                                seed: 31,
                                                geolocation: .init(mode: .deny),
                                                addsNoise: false)

        let realCanvas = try await evaluate(Self.canvasProbe, settings: nil)
        let canvas = try await evaluate(Self.canvasProbe, settings: settings)
        let realWebGL = try await evaluate(Self.webGLProbe, settings: nil)
        let webGL = try await evaluate(Self.webGLProbe, settings: settings)
        let realAudio = try await evaluate(Self.audioProbe, settings: nil)
        let audio = try await evaluate(Self.audioProbe, settings: settings)

        XCTAssertEqual(canvas["image"] as? String, realCanvas["image"] as? String)
        XCTAssertEqual(canvas["pixels"] as? String, realCanvas["pixels"] as? String)
        XCTAssertEqual(webGL["pixels"] as? String, realWebGL["pixels"] as? String)
        XCTAssertEqual(audio["sum"] as? String, realAudio["sum"] as? String)
    }

    func testWebGL_keepsTheRealRendererAndAddsTheProfilesNoise() async throws {
        let settings = TotusFingerprintSettings(templateID: "iphone-16", seed: 1)

        let real = try await evaluate(Self.webGLProbe, settings: nil)
        let page = try await evaluate(Self.webGLProbe, settings: settings)
        let again = try await evaluate(Self.webGLProbe, settings: settings)

        XCTAssertEqual(real["available"] as? Bool, true)
        XCTAssertEqual(page["vendor"] as? String, real["vendor"] as? String)
        XCTAssertEqual(page["renderer"] as? String, real["renderer"] as? String)
        XCTAssertNotEqual(page["pixels"] as? String, real["pixels"] as? String)
        XCTAssertEqual(page["pixels"] as? String, again["pixels"] as? String, "The same seed, the same noise")
    }

    func testAudio_isTheSameInAProfileAndDiffersBetweenProfiles() async throws {
        let profile = TotusFingerprintSettings(templateID: "iphone-16", seed: 21)
        let otherProfile = TotusFingerprintSettings(templateID: "iphone-16", seed: 22)

        let real = try await evaluate(Self.audioProbe, settings: nil)
        let firstVisit = try await evaluate(Self.audioProbe, settings: profile)
        let secondVisit = try await evaluate(Self.audioProbe, settings: profile)
        let other = try await evaluate(Self.audioProbe, settings: otherProfile)

        let sum = try XCTUnwrap(firstVisit["sum"] as? String)
        XCTAssertEqual(sum, secondVisit["sum"] as? String)
        XCTAssertNotEqual(sum, other["sum"] as? String)
        XCTAssertNotEqual(sum, real["sum"] as? String)
        XCTAssertEqual(firstVisit["readsAgreeWithEachOther"] as? Bool, true)
    }

    func testFrames_theScriptReachesBlankFramesBeforeThePageDoes() async throws {
        let page = try await evaluate(Self.framesProbe, settings: TotusFingerprintSettings(templateID: "iphone-16",
                                                                                           seed: 1))
        let real = try await evaluate(Self.framesProbe, settings: nil)

        for frame in ["page", "blank", "sourceBeforeLoading", "sourceAfterLoading", "fromMarkup", "nested"] {
            XCTAssertEqual(page[frame] as? Bool, true, frame)
            XCTAssertEqual(real[frame] as? Bool, false, frame)
        }
        XCTAssertEqual(page["frameGetterLooksNative"] as? Bool, true)
        XCTAssertEqual(page["frameGetterIsOfTheFrame"] as? Bool, true)
        XCTAssertEqual(page["blankCanvasIsThePages"] as? Bool, true)
        XCTAssertNotEqual(page["pageCanvas"] as? String, real["pageCanvas"] as? String)
        XCTAssertNotEqual(real["workerCanvas"] as? String, "no answer")
        XCTAssertEqual(page["workerCanvas"] as? String,
                       real["workerCanvas"] as? String,
                       "Workers read the real canvas, as the help page says")
    }

    func testGeolocation_deniesOrGivesTheFixedLocation() async throws {
        let real = try await evaluate(Self.permissionProbe, settings: nil)
        let denied = try await evaluate(Self.geolocationProbe,
                                        settings: TotusFingerprintSettings(templateID: "iphone-16",
                                                                           seed: 1,
                                                                           geolocation: .init(mode: .deny)))
        let fixed = try await evaluate(Self.geolocationProbe,
                                       settings: TotusFingerprintSettings(templateID: "iphone-16",
                                                                          seed: 1,
                                                                          geolocation: .init(mode: .fixed,
                                                                                             latitude: 48.85,
                                                                                             longitude: 2.35,
                                                                                             accuracy: 25)))

        XCTAssertEqual(denied["code"] as? Int, 1)
        XCTAssertEqual(denied["isError"] as? Bool, true)
        XCTAssertEqual(fixed["latitude"] as? Double, 48.85)
        XCTAssertEqual(fixed["longitude"] as? Double, 2.35)
        XCTAssertEqual(fixed["accuracy"] as? Double, 25)
        XCTAssertEqual(fixed["isPosition"] as? Bool, true)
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
            gl: (() => {
                const gl = document.createElement("canvas").getContext("webgl");
                return gl ? [gl.getParameter(0x9245), gl.getParameter(0x9246)].join() : "none";
            })()
        };
        """

    /// For each replaced property: its attributes and, for each function, what a page can read of it.
    private static let shapeProbe = """
        const entries = [
            ["Function.prototype", "toString"],
            ["HTMLCanvasElement.prototype", "toDataURL"], ["HTMLCanvasElement.prototype", "toBlob"],
            ["HTMLCanvasElement.prototype", "getContext"], ["CanvasRenderingContext2D.prototype", "getImageData"],
            ["WebGLRenderingContext.prototype", "getParameter"], ["WebGLRenderingContext.prototype", "readPixels"],
            ["AudioBuffer.prototype", "getChannelData"], ["AudioBuffer.prototype", "copyFromChannel"],
            ["AnalyserNode.prototype", "getFloatFrequencyData"], ["Geolocation.prototype", "getCurrentPosition"],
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
            try { new HTMLCanvasElement.prototype.toDataURL(); return "constructed"; } catch (error) { return error.name; }
        })();
        result.wrongThis = (() => {
            const getter = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, "contentWindow").get;
            try { return String(getter.call({})); }
            catch (error) { return error.name; }
        })();
        return result;
        """

    private static let canvasProbe = """
        const canvas = document.createElement("canvas");
        canvas.width = 220;
        canvas.height = 60;
        const context = canvas.getContext("2d");
        context.fillStyle = "#f60";
        context.fillRect(10, 10, 100, 45);
        context.fillStyle = "#069";
        context.font = "16px Arial";
        context.fillText("Totus fingerprint 😃", 4, 30);
        context.beginPath();
        context.arc(180, 30, 20, 0, Math.PI * 2);
        context.strokeStyle = "rgba(102, 204, 0, 0.7)";
        context.stroke();
        const whole = context.getImageData(0, 0, 220, 60).data;
        const part = context.getImageData(5, 5, 60, 40).data;
        let partMatchesWhole = true;
        for (let y = 0; y < 40; y++) {
            for (let x = 0; x < 60 * 4; x++) {
                if (part[y * 60 * 4 + x] !== whole[(y + 5) * 220 * 4 + 5 * 4 + x]) { partMatchesWhole = false; }
            }
        }
        const plain = context.getImageData(20, 42, 80, 8).data;
        let plainAreaIsAsDrawn = true;
        for (let index = 0; index < plain.length; index += 4) {
            if (plain[index] !== 255 || plain[index + 1] !== 102 || plain[index + 2] !== 0 || plain[index + 3] !== 255) {
                plainAreaIsAsDrawn = false;
            }
        }
        const blobSize = await new Promise(resolve => canvas.toBlob(blob => resolve(blob ? blob.size : 0)));
        return {
            image: canvas.toDataURL(), pixels: Array.from(whole).join(), partMatchesWhole, plainAreaIsAsDrawn, blobSize
        };
        """

    private static let webGLProbe = """
        const canvas = document.createElement("canvas");
        canvas.width = 32;
        canvas.height = 32;
        const gl = canvas.getContext("webgl", { preserveDrawingBuffer: true });
        if (!gl) { return { available: false }; }
        gl.getExtension("WEBGL_debug_renderer_info");
        const vertex = gl.createShader(gl.VERTEX_SHADER);
        gl.shaderSource(vertex, "attribute vec2 p; varying vec2 v; void main() { v = p; gl_Position = vec4(p, 0.0, 1.0); }");
        gl.compileShader(vertex);
        const fragment = gl.createShader(gl.FRAGMENT_SHADER);
        gl.shaderSource(fragment,
            "precision mediump float; varying vec2 v; void main() { gl_FragColor = vec4(v * 0.5 + 0.5, 0.3, 1.0); }");
        gl.compileShader(fragment);
        const program = gl.createProgram();
        gl.attachShader(program, vertex);
        gl.attachShader(program, fragment);
        gl.linkProgram(program);
        gl.useProgram(program);
        gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, 0, 1]), gl.STATIC_DRAW);
        const location = gl.getAttribLocation(program, "p");
        gl.enableVertexAttribArray(location);
        gl.vertexAttribPointer(location, 2, gl.FLOAT, false, 0, 0);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
        const pixels = new Uint8Array(32 * 32 * 4);
        gl.readPixels(0, 0, 32, 32, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
        return { available: true, vendor: gl.getParameter(0x9245), renderer: gl.getParameter(0x9246),
            pixels: Array.from(pixels).join() };
        """

    private static let audioProbe = """
        const context = new OfflineAudioContext(1, 5000, 44100);
        const oscillator = context.createOscillator();
        oscillator.type = "triangle";
        oscillator.frequency.value = 10000;
        const compressor = context.createDynamicsCompressor();
        compressor.threshold.value = -50;
        compressor.knee.value = 40;
        compressor.ratio.value = 12;
        compressor.attack.value = 0;
        compressor.release.value = 0.25;
        oscillator.connect(compressor);
        compressor.connect(context.destination);
        oscillator.start(0);
        const buffer = await context.startRendering();
        const total = data => {
            let sum = 0;
            for (let index = 4500; index < 5000; index++) { sum += Math.abs(data[index]); }
            return sum;
        };
        const sum = total(buffer.getChannelData(0));
        const copy = new Float32Array(5000);
        buffer.copyFromChannel(copy, 0, 0);
        return { sum: String(sum), readsAgreeWithEachOther: sum === total(buffer.getChannelData(0)) && sum === total(copy) };
        """

    /// Whether the page and the frames it adds have the script, told by the token it answers to, and what a worker
    /// reads of a canvas.
    private static let framesProbe = """
        const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
        const hasScript = scope => {
            try { return scope.Function.prototype.toString.call("\(token)") === "\(token)"; } catch (error) { return false; }
        };
        const draw = canvas => {
            const context = canvas.getContext("2d");
            context.fillStyle = "#f60";
            context.fillRect(4, 4, 50, 30);
            context.beginPath();
            context.arc(90, 20, 15, 0, Math.PI * 2);
            context.strokeStyle = "rgba(102, 204, 0, 0.7)";
            context.stroke();
            return Array.from(context.getImageData(0, 0, canvas.width, canvas.height).data).join();
        };
        const canvasIn = scope => {
            const canvas = scope.document.createElement("canvas");
            canvas.width = 120;
            canvas.height = 40;
            return draw(canvas);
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
        const workerSource = "const draw = " + draw.toString() + "; postMessage(draw(new OffscreenCanvas(120, 40)));";
        const workerCanvas = await Promise.race([
            new Promise(resolve => {
                new Worker(URL.createObjectURL(new Blob([workerSource]))).onmessage = event => resolve(event.data);
            }),
            sleep(5000).then(() => "no answer")
        ]);
        return {
            page: hasScript(window),
            blank: hasScript(blank.contentWindow),
            sourceBeforeLoading,
            sourceAfterLoading: hasScript(source.contentWindow),
            fromMarkup,
            nested,
            frameGetterLooksNative: blank.contentWindow.Function.prototype.toString.call(getter).includes("[native code]"),
            frameGetterIsOfTheFrame: Object.getPrototypeOf(getter) === blank.contentWindow.Function.prototype,
            pageCanvas: canvasIn(window),
            blankCanvasIsThePages: canvasIn(blank.contentWindow) === canvasIn(window),
            workerCanvas
        };
        """

    private static let geolocationProbe = """
        const answer = await new Promise(resolve => navigator.geolocation.getCurrentPosition(
            position => resolve({
                latitude: position.coords.latitude,
                longitude: position.coords.longitude,
                accuracy: position.coords.accuracy,
                isPosition: position instanceof GeolocationPosition && position.coords instanceof GeolocationCoordinates
            }),
            error => resolve({ code: error.code, isError: error instanceof GeolocationPositionError })
        ));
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
