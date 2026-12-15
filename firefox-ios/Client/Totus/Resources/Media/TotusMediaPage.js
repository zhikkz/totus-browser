/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Tells the media collector (TotusMediaCollector.js, in an isolated content world) which videos the page loads and
// whether it uses DRM. Only a script in the page's content world can wrap what the page calls, so this one runs there,
// at document start in every frame of an http or https document. It wraps fetch, XMLHttpRequest, the src of media and
// source elements, MediaSource, object URLs of a MediaSource and the EME entry points. The wrapped functions keep the
// name, length and source text of the originals, get the same this and arguments, return and throw what the originals
// do, and nothing here throws into the page. Each report is a CustomEvent on the document whose detail is a JSON
// string with the token. The app fills in CONFIG with the event name and the token, both random for each launch.
// After it reports DRM, or the collector tells it to stop, it reports nothing more.
(function () {
  "use strict";

  const CONFIG = __TOTUS_MEDIA_PAGE_CONFIG__;

  const win = window;
  const doc = document;
  const scheme = win.location.protocol;
  if (scheme !== "http:" && scheme !== "https:") {
    return;
  }

  const EVENT = String(CONFIG.event);
  const TOKEN = String(CONFIG.token);
  const LIMIT = 300;
  const MAX_URL = 4096;
  const MAX_TEXT = 255;
  // The detail of the collector's event that stops the reports.
  const STOP = "stop\n" + TOKEN;
  // The detail of the event a second copy of this script sends; the first one cancels it.
  const HELLO = "hello\n" + TOKEN;

  // Taken before the page runs, so that what it replaces later does not change what this script calls.
  const apply = Reflect.apply;
  const defineProperty = Object.defineProperty;
  const getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
  const getPrototypeOf = Object.getPrototypeOf;
  const objectCreate = Object.create;
  const stringify = JSON.stringify;
  const toLowerCase = String.prototype.toLowerCase;
  const trim = String.prototype.trim;
  const indexOf = String.prototype.indexOf;
  const lastIndexOf = String.prototype.lastIndexOf;
  const stringSlice = String.prototype.slice;
  const WeakMapConstructor = WeakMap;
  const weakMapGet = WeakMap.prototype.get;
  const weakMapSet = WeakMap.prototype.set;
  const weakMapHas = WeakMap.prototype.has;
  const promiseThen = win.Promise.prototype.then;
  const URLConstructor = win.URL;
  const CustomEventConstructor = win.CustomEvent;
  const dispatchEvent = win.EventTarget.prototype.dispatchEvent;
  const addEventListener = win.EventTarget.prototype.addEventListener;
  const preventDefault = win.Event.prototype.preventDefault;
  const functionToString = win.Function.prototype.toString;
  const urlHref = getterOf(URLConstructor.prototype, "href");
  const urlProtocol = getterOf(URLConstructor.prototype, "protocol");
  const urlPathname = getterOf(URLConstructor.prototype, "pathname");
  const baseURI = getterOf(win.Node.prototype, "baseURI");
  const localName = getterOf(win.Element.prototype, "localName");
  const eventDetail = getterOf(CustomEventConstructor.prototype, "detail");
  const requestURL = win.Request ? getterOf(win.Request.prototype, "url") : null;
  const mediaPrototype = win.HTMLMediaElement ? win.HTMLMediaElement.prototype : null;
  const sourcePrototype = win.HTMLSourceElement ? win.HTMLSourceElement.prototype : null;
  const mediaSrc = getterOf(mediaPrototype, "src");
  const sourceSrc = getterOf(sourcePrototype, "src");

  // What is worth reporting: playlists, manifests and whole video or audio files, by the extension of the path or the
  // MIME type of a response. Media segments would only be noise: .ts, .m4s, .aac, .vtt and the like, and the byte
  // ranges of one file, which come to the same URL. The app classifies what arrives again (TotusMediaClassifier).
  const PATH_KINDS = nullObject({ m3u8: "list", mpd: "list", mp4: "file", m4v: "file", mov: "file", webm: "file" });
  const SEGMENT_PATHS = nullObject({
    ts: true, m4s: true, m4f: true, aac: true, ac3: true, ec3: true, vtt: true, webvtt: true, cmfv: true, cmfa: true,
    cmft: true
  });
  const TYPE_KINDS = nullObject({
    "application/vnd.apple.mpegurl": "list", "application/x-mpegurl": "list", "audio/mpegurl": "list",
    "audio/x-mpegurl": "list", "application/dash+xml": "list", "video/mp4": "file", "video/quicktime": "file",
    "video/webm": "file", "video/x-m4v": "file", "audio/mp4": "file", "audio/mpeg": "file"
  });

  // Replacement functions and the source text of what they replace.
  const fakes = new WeakMapConstructor();
  const reported = objectCreate(null);
  let reportCount = 0;
  let stopped = false;
  let usesMediaSource = false;
  let mediaSourceReadyState = null;

  // Only while installing: for...in would also list what the page adds to Object.prototype.
  function nullObject(properties) {
    const result = objectCreate(null);
    for (const key in properties) {
      result[key] = properties[key];
    }
    return result;
  }

  function safely(action, a, b, c) {
    try {
      return action(a, b, c);
    } catch (e) {
      return null;
    }
  }

  function ownerOf(object, key) {
    let current = object;
    while (current) {
      if (getOwnPropertyDescriptor(current, key)) {
        return current;
      }
      current = getPrototypeOf(current);
    }
    return null;
  }

  function getterOf(object, key) {
    const owner = object ? ownerOf(object, key) : null;
    const descriptor = owner ? getOwnPropertyDescriptor(owner, key) : undefined;
    return descriptor && typeof descriptor.get === "function" ? descriptor.get : null;
  }

  // MARK: - Reports

  function report(type, url, mimeType, keySystem, source) {
    if (stopped || (type !== "protected" && reportCount >= LIMIT)) {
      return;
    }
    const key = type + "\n" + url + "\n" + mimeType;
    if (reported[key] === true) {
      return;
    }
    reported[key] = true;
    reportCount++;
    if (type === "protected") {
      stopped = true;
    }
    const message = objectCreate(null);
    message.token = TOKEN;
    message.type = type;
    message.url = url;
    message.mimeType = mimeType;
    message.keySystem = keySystem;
    message.source = source;
    const init = objectCreate(null);
    init.detail = stringify(message);
    apply(dispatchEvent, doc, [new CustomEventConstructor(EVENT, init)]);
  }

  // Each frame runs this once: a second copy, as when the app adds the scripts twice, finds the first through an event
  // that only they and the collector know of, and leaves. Nothing is left on the page's objects to find.
  function isFirstCopy() {
    const init = objectCreate(null);
    init.detail = HELLO;
    init.cancelable = true;
    return apply(dispatchEvent, doc, [new CustomEventConstructor(EVENT, init)]);
  }

  function listen() {
    apply(addEventListener, doc, [EVENT, function (event) {
      try {
        const detail = apply(eventDetail, event, []);
        if (detail === STOP) {
          stopped = true;
        } else if (detail === HELLO) {
          apply(preventDefault, event, []);
        }
      } catch (e) {
        // Not a CustomEvent: not one of ours.
      }
    }, true]);
  }

  function shortText(value) {
    return typeof value === "string" ? apply(stringSlice, value, [0, MAX_TEXT]) : "";
  }

  // The absolute http or https URL of `raw`, a string; null for anything else. Nothing of the page's runs to get it.
  function absolute(raw) {
    if (typeof raw !== "string" || raw === "" || raw.length > MAX_URL) {
      return null;
    }
    const url = new URLConstructor(raw, apply(baseURI, doc, []));
    const protocol = apply(urlProtocol, url, []);
    return protocol === "http:" || protocol === "https:" ? url : null;
  }

  // The URL a fetch or an XMLHttpRequest gets for a string, a URL or a Request. Other objects would run the page's
  // own code to become a string, so they are left out.
  function urlOfInput(input) {
    if (typeof input === "string") {
      return absolute(input);
    }
    if (input === null || typeof input !== "object") {
      return null;
    }
    if (requestURL) {
      try {
        return absolute(apply(requestURL, input, []));
      } catch (e) {
        // Not a Request.
      }
    }
    return absolute(apply(urlHref, input, []));
  }

  function extensionOf(url) {
    const path = apply(urlPathname, url, []);
    const dot = apply(lastIndexOf, path, ["."]);
    return dot > apply(lastIndexOf, path, ["/"]) ? apply(toLowerCase, apply(stringSlice, path, [dot + 1]), []) : "";
  }

  function mimeOf(value) {
    if (typeof value !== "string") {
      return "";
    }
    const end = apply(indexOf, value, [";"]);
    return apply(toLowerCase, apply(trim, end < 0 ? value : apply(stringSlice, value, [0, end]), []), []);
  }

  // `mimeType` is the essence of a response's type, or "" before there is one.
  function noteMedia(url, mimeType, source) {
    const extension = extensionOf(url);
    if (SEGMENT_PATHS[extension] === true) {
      return;
    }
    const byPath = PATH_KINDS[extension];
    const byType = TYPE_KINDS[mimeType];
    if (byPath === undefined && byType === undefined) {
      return;
    }
    // While the page feeds a MediaSource, a response that only its type marks as video is a segment it appends.
    if (byPath === undefined && byType === "file" && usesMediaSource) {
      return;
    }
    report("media", apply(urlHref, url, []), byType === undefined ? "" : mimeType, "", source);
  }

  function noteElement(element) {
    const name = apply(localName, element, []);
    const getter = name === "source" ? sourceSrc : name === "video" || name === "audio" ? mediaSrc : null;
    const url = getter ? absolute(apply(getter, element, [])) : null;
    if (url) {
      noteMedia(url, "", "element");
    }
  }

  function noteMediaSource(mimeType, source) {
    usesMediaSource = true;
    report("mse", "", shortText(mimeType), "", source);
  }

  // A MediaSource given to an object URL or a media element; other objects are left alone.
  function noteObject(object, source) {
    if (mediaSourceReadyState && object !== null && typeof object === "object") {
      apply(mediaSourceReadyState, object, []);
      noteMediaSource("", source);
    }
  }

  function noteProtected(keySystem, source) {
    report("protected", "", "", shortText(keySystem), source);
  }

  // MARK: - Replacing functions

  function sourceOf(fn) {
    return apply(weakMapHas, fakes, [fn]) ? apply(weakMapGet, fakes, [fn]) : apply(functionToString, fn, []);
  }

  // A function that calls `body` with the original and the arguments, shaped like `original`: no prototype, not a
  // constructor, the same name, length and source text.
  function makeFunction(original, body) {
    const name = original.name;
    const holder = {
      [name](...args) {
        return apply(body, this, [original, args]);
      }
    };
    const fn = holder[name];
    defineProperty(fn, "length", nullObject({ value: original.length }));
    apply(weakMapSet, fakes, [fn, sourceOf(original)]);
    return fn;
  }

  // Replaces the method where `object` or the first of its prototypes that has it defines it.
  function replaceMethod(object, key, body) {
    const owner = object ? ownerOf(object, key) : null;
    const descriptor = owner ? getOwnPropertyDescriptor(owner, key) : undefined;
    if (!descriptor || typeof descriptor.value !== "function") {
      return;
    }
    defineProperty(owner, key, nullObject({
      value: makeFunction(descriptor.value, body),
      writable: descriptor.writable,
      enumerable: descriptor.enumerable,
      configurable: descriptor.configurable
    }));
  }

  function replaceSetter(object, key, body) {
    const owner = object ? ownerOf(object, key) : null;
    const descriptor = owner ? getOwnPropertyDescriptor(owner, key) : undefined;
    if (!descriptor || typeof descriptor.set !== "function") {
      return;
    }
    defineProperty(owner, key, nullObject({
      get: descriptor.get,
      set: makeFunction(descriptor.set, body),
      enumerable: descriptor.enumerable,
      configurable: descriptor.configurable
    }));
  }

  // Reports DRM with the key system `keySystemOf` reads from this and the arguments, then calls the original.
  function reportsDRM(object, key, keySystemOf) {
    replaceMethod(object, key, function (original, args) {
      safely(noteProtected, keySystemOf ? safely(keySystemOf, this, args) : "", key);
      return apply(original, this, args);
    });
  }

  // MARK: - Requests

  function patchFetch() {
    const responseHeaders = getterOf(win.Response.prototype, "headers");
    const responseURL = getterOf(win.Response.prototype, "url");
    const headersGet = win.Headers.prototype.get;

    function noteResponse(response, url) {
      const mimeType = mimeOf(apply(headersGet, apply(responseHeaders, response, []), ["content-type"]));
      if (mimeType !== "") {
        const raw = apply(responseURL, response, []);
        noteMedia((raw ? absolute(raw) : null) || url, mimeType, "fetch");
      }
    }

    function watchResponse(promise, url) {
      apply(promiseThen, promise, [function (response) {
        safely(noteResponse, response, url);
      }, function () {
        // The page handles its own failures.
      }]);
    }

    replaceMethod(win, "fetch", function (original, args) {
      const url = safely(urlOfInput, args[0]);
      if (url) {
        safely(noteMedia, url, "", "fetch");
      }
      const promise = apply(original, this, args);
      if (url) {
        safely(watchResponse, promise, url);
      }
      return promise;
    });
  }

  function patchXMLHttpRequest() {
    const prototype = win.XMLHttpRequest.prototype;
    const getResponseHeader = prototype.getResponseHeader;
    const responseURL = getterOf(prototype, "responseURL");
    const requests = new WeakMapConstructor();

    function noteLoad(request) {
      const url = apply(weakMapGet, requests, [request]);
      const mimeType = url ? mimeOf(apply(getResponseHeader, request, ["content-type"])) : "";
      if (mimeType !== "") {
        const raw = apply(responseURL, request, []);
        noteMedia((raw ? absolute(raw) : null) || url, mimeType, "xhr");
      }
    }

    function onLoad() {
      safely(noteLoad, this);
    }

    function noteOpen(request, input) {
      const isNew = !apply(weakMapHas, requests, [request]);
      // Forgets the URL of an earlier open first, in case this one has none.
      apply(weakMapSet, requests, [request, null]);
      if (isNew) {
        apply(addEventListener, request, ["load", onLoad]);
      }
      const url = urlOfInput(input);
      apply(weakMapSet, requests, [request, url]);
      if (url) {
        noteMedia(url, "", "xhr");
      }
    }

    replaceMethod(prototype, "open", function (original, args) {
      const result = apply(original, this, args);
      safely(noteOpen, this, args[1]);
      return result;
    });
  }

  // MARK: - Media elements and MediaSource

  function patchElements() {
    function setsSource(original, args) {
      apply(original, this, args);
      safely(noteElement, this);
    }
    replaceSetter(mediaPrototype, "src", setsSource);
    replaceSetter(sourcePrototype, "src", setsSource);
    replaceSetter(mediaPrototype, "srcObject", function (original, args) {
      apply(original, this, args);
      safely(noteObject, args[0], "srcObject");
    });
    replaceMethod(win.Element.prototype, "setAttribute", function (original, args) {
      const result = apply(original, this, args);
      const name = args[0];
      if (typeof name === "string" && name.length === 3 && apply(toLowerCase, name, []) === "src") {
        safely(noteElement, this);
      }
      return result;
    });
  }

  function patchMediaSource() {
    // On iPhone only ManagedMediaSource is exposed; it inherits addSourceBuffer from the MediaSource prototype.
    const types = [win.MediaSource, win.ManagedMediaSource];
    const patched = [];
    for (let index = 0; index < types.length; index++) {
      const prototype = types[index] ? types[index].prototype : null;
      if (!prototype) {
        continue;
      }
      mediaSourceReadyState = mediaSourceReadyState || getterOf(prototype, "readyState");
      const owner = ownerOf(prototype, "addSourceBuffer");
      if (!owner || owner === patched[0] || owner === patched[1]) {
        continue;
      }
      patched[patched.length] = owner;
      replaceMethod(owner, "addSourceBuffer", function (original, args) {
        const buffer = apply(original, this, args);
        safely(noteMediaSource, args[0], "addSourceBuffer");
        return buffer;
      });
    }
    replaceMethod(URLConstructor, "createObjectURL", function (original, args) {
      const result = apply(original, this, args);
      safely(noteObject, args[0], "createObjectURL");
      return result;
    });
  }

  // MARK: - DRM

  function firstArgument(self, args) {
    return args[0];
  }

  function patchDRM() {
    reportsDRM(win.Navigator.prototype, "requestMediaKeySystemAccess", firstArgument);
    const access = win.MediaKeySystemAccess ? win.MediaKeySystemAccess.prototype : null;
    const accessKeySystem = getterOf(access, "keySystem");
    reportsDRM(access, "createMediaKeys", function (self) {
      return apply(accessKeySystem, self, []);
    });
    const keys = win.MediaKeys ? win.MediaKeys.prototype : null;
    reportsDRM(keys, "createSession", null);
    reportsDRM(keys, "setServerCertificate", null);
    reportsDRM(mediaPrototype, "setMediaKeys", null);
    // WebKit's legacy EME. Its constructor stays as it is: keys it makes are of no use without the calls below.
    const LegacyKeys = win.WebKitMediaKeys;
    const legacyKeySystem = getterOf(LegacyKeys ? LegacyKeys.prototype : null, "keySystem");
    reportsDRM(LegacyKeys, "isTypeSupported", firstArgument);
    reportsDRM(LegacyKeys ? LegacyKeys.prototype : null, "createSession", function (self) {
      return apply(legacyKeySystem, self, []);
    });
    reportsDRM(mediaPrototype, "webkitSetMediaKeys", function (self, args) {
      return apply(legacyKeySystem, args[0], []);
    });
  }

  // Last, so that every replacement above shows the source text of what it replaced. A page that already had another
  // replacement of toString keeps it for everything else.
  function patchToString() {
    replaceMethod(win.Function.prototype, "toString", function (original, args) {
      if (typeof this === "function" && apply(weakMapHas, fakes, [this])) {
        return apply(weakMapGet, fakes, [this]);
      }
      return apply(original, this, args);
    });
  }

  if (safely(isFirstCopy) !== true) {
    return;
  }
  safely(listen);
  safely(patchFetch);
  safely(patchXMLHttpRequest);
  safely(patchElements);
  safely(patchMediaSource);
  safely(patchDRM);
  safely(patchToString);
})();
