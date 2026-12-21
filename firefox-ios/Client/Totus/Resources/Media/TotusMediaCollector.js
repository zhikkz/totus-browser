/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Collects the videos a page plays and whether it uses DRM, and tells the app (TotusMediaSniffer). It runs in an
// isolated content world at document start in every frame of an http or https document, so the page can neither see
// nor change it, and only this world can reach the app's message handler. It takes the reports of TotusMediaPage.js,
// its half in the page's world, only with that script's token, and looks for itself: media and source elements in the
// DOM, the resources the page loads, and the events of encrypted media. Like TotusMediaPage.js it keeps playlists,
// manifests and whole files, not segments. Once the page uses DRM it tells the app, stops looking, tells
// TotusMediaPage.js to stop and sends nothing more. The app fills in CONFIG: the event name and both tokens.
(function () {
  "use strict";

  const CONFIG = __TOTUS_MEDIA_COLLECTOR_CONFIG__;

  const scheme = location.protocol;
  if (scheme !== "http:" && scheme !== "https:") {
    return;
  }
  const handlers = window.webkit && window.webkit.messageHandlers;
  const handler = handlers && handlers.totusMedia;
  // Properties of this world's window are not the page's: only this script sees the marker.
  const MARKER = "totusMediaCollector";
  if (!handler || Object.getOwnPropertyDescriptor(window, MARKER)) {
    return;
  }
  Object.defineProperty(window, MARKER, { value: true });

  const EVENT = String(CONFIG.event);
  const PAGE_TOKEN = String(CONFIG.pageToken);
  const NATIVE_TOKEN = String(CONFIG.nativeToken);
  const STOP = "stop\n" + PAGE_TOKEN;
  const LIMIT = 300;
  const MAX_DETAIL = 16384;
  const MAX_URL = 4096;
  const MAX_TEXT = 255;
  const MAX_SOURCE = 32;
  const MEDIA_SELECTOR = "video,audio,source";
  // As in TotusMediaPage.js.
  const PATH_KINDS = new Map([["m3u8", "list"], ["mpd", "list"], ["mp4", "file"], ["m4v", "file"], ["mov", "file"],
    ["webm", "file"]]);
  const SEGMENT_PATHS = new Set(["ts", "m4s", "m4f", "aac", "ac3", "ec3", "vtt", "webvtt", "cmfv", "cmfa", "cmft"]);
  const TYPE_KINDS = new Map([["application/vnd.apple.mpegurl", "list"], ["application/x-mpegurl", "list"],
    ["audio/mpegurl", "list"], ["audio/x-mpegurl", "list"], ["application/dash+xml", "list"], ["video/mp4", "file"],
    ["video/quicktime", "file"], ["video/webm", "file"], ["video/x-m4v", "file"], ["audio/mp4", "file"],
    ["audio/mpeg", "file"]]);

  const sent = new Set();
  // What went to the app, sent again when the page comes back from the back-forward cache: the app starts the page
  // over when it commits.
  const history = [];
  const listeners = [];
  const observers = [];
  let protectedMessage = null;
  let stopped = false;

  function guarded(action) {
    return function (argument) {
      try {
        action(argument);
      } catch (e) {
        // Nothing of the page depends on this script.
      }
    };
  }

  function listen(target, type, action) {
    const listener = guarded(action);
    target.addEventListener(type, listener, true);
    listeners.push([target, type, listener]);
  }

  function send(message) {
    try {
      handler.postMessage(message);
    } catch (e) {
      // The handler went away with the tab.
    }
  }

  function post(type, url, mimeType, keySystem, source) {
    if (stopped || (type !== "protected" && sent.size >= LIMIT)) {
      return;
    }
    const key = type + "\n" + url + "\n" + mimeType;
    if (sent.has(key)) {
      return;
    }
    sent.add(key);
    const message = { token: NATIVE_TOKEN, type, url, mimeType, keySystem, source };
    if (type === "protected") {
      protectedMessage = message;
    } else {
      history.push(message);
    }
    send(message);
  }

  function protect(keySystem, source) {
    if (stopped) {
      return;
    }
    post("protected", "", "", keySystem, source);
    stop();
  }

  function stop() {
    stopped = true;
    for (const observer of observers) {
      observer.disconnect();
    }
    observers.length = 0;
    for (const [target, type, listener] of listeners) {
      target.removeEventListener(type, listener, true);
    }
    listeners.length = 0;
    history.length = 0;
    document.dispatchEvent(new CustomEvent(EVENT, { detail: STOP }));
  }

  // MARK: - What counts

  function text(value, limit) {
    if (value === undefined) {
      return "";
    }
    return typeof value === "string" && value.length <= limit ? value : null;
  }

  function essence(mimeType) {
    return typeof mimeType === "string" ? mimeType.split(";")[0].trim().toLowerCase() : "";
  }

  // The absolute http or https URL of `raw` without its fragment, or null.
  function resolve(raw) {
    if (typeof raw !== "string" || raw === "" || raw.length > MAX_URL) {
      return null;
    }
    let url;
    try {
      url = new URL(raw, document.baseURI);
    } catch (e) {
      return null;
    }
    if (url.protocol !== "http:" && url.protocol !== "https:") {
      return null;
    }
    url.hash = "";
    return url.href.length <= MAX_URL ? url.href : null;
  }

  function isMedia(href, mimeType) {
    const path = new URL(href).pathname;
    const dot = path.lastIndexOf(".");
    const extension = dot > path.lastIndexOf("/") ? path.slice(dot + 1).toLowerCase() : "";
    return !SEGMENT_PATHS.has(extension) && (TYPE_KINDS.has(essence(mimeType)) || PATH_KINDS.has(extension));
  }

  // MARK: - Reports of TotusMediaPage.js

  function receive(event) {
    const detail = event.detail;
    if (typeof detail !== "string" || detail.length > MAX_DETAIL) {
      return;
    }
    let report;
    try {
      report = JSON.parse(detail);
    } catch (e) {
      return;
    }
    if (!report || typeof report !== "object" || report.token !== PAGE_TOKEN) {
      return;
    }
    const source = text(report.source, MAX_SOURCE);
    const mimeType = text(report.mimeType, MAX_TEXT);
    if (source === null || mimeType === null) {
      return;
    }
    if (report.type === "media") {
      const url = resolve(report.url);
      if (url) {
        post("media", url, mimeType, "", source);
      }
    } else if (report.type === "mse") {
      post("mse", "", mimeType, "", source);
    } else if (report.type === "protected") {
      protect(text(report.keySystem, MAX_TEXT) || "", source);
    }
  }

  // MARK: - The DOM and the resources

  function noteSource(raw, mimeType, source) {
    if (typeof raw !== "string" || raw === "") {
      return;
    }
    if (raw.slice(0, 5).toLowerCase() === "blob:") {
      post("mse", "", "", "", source);
      return;
    }
    const url = resolve(raw);
    const type = TYPE_KINDS.has(essence(mimeType)) && mimeType.length <= MAX_TEXT ? mimeType : "";
    if (url && isMedia(url, type)) {
      post("media", url, type, "", source);
    }
  }

  function scanElement(element) {
    const name = element.localName;
    if (name === "source") {
      noteSource(element.src, element.type, "element");
      return;
    }
    if (name !== "video" && name !== "audio") {
      return;
    }
    const legacyKeys = element.webkitKeys;
    if (element.mediaKeys || legacyKeys) {
      protect(legacyKeys && typeof legacyKeys.keySystem === "string" ? legacyKeys.keySystem : "", "mediaKeys");
      return;
    }
    noteSource(element.src, "", "element");
    noteSource(element.currentSrc, "", "element");
  }

  function scanTree(root) {
    if (stopped || !root) {
      return;
    }
    if (root.nodeType === Node.ELEMENT_NODE) {
      scanElement(root);
    }
    if (typeof root.querySelectorAll !== "function") {
      return;
    }
    const found = root.querySelectorAll(MEDIA_SELECTOR);
    for (let index = 0; index < found.length && !stopped; index++) {
      scanElement(found[index]);
    }
  }

  function watchDocument() {
    const observer = new MutationObserver(guarded(function (records) {
      for (let index = 0; index < records.length && !stopped; index++) {
        const record = records[index];
        if (record.type === "attributes") {
          scanElement(record.target);
          continue;
        }
        const added = record.addedNodes;
        for (let item = 0; item < added.length && !stopped; item++) {
          if (added[item].nodeType === Node.ELEMENT_NODE) {
            scanTree(added[item]);
          }
        }
      }
    }));
    observer.observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ["src"] });
    observers.push(observer);
  }

  function watchResources() {
    if (typeof PerformanceObserver !== "function") {
      return;
    }
    const observer = new PerformanceObserver(guarded(function (list) {
      const entries = list.getEntries();
      for (let index = 0; index < entries.length && !stopped; index++) {
        const url = resolve(entries[index].name);
        if (url && isMedia(url, "")) {
          post("media", url, "", "", "resource");
        }
      }
    }));
    observer.observe({ type: "resource", buffered: true });
    observers.push(observer);
  }

  // Media events do not bubble, but listeners on the document still get them while capturing.
  listen(document, EVENT, receive);
  listen(document, "encrypted", function () {
    protect("", "encrypted");
  });
  listen(document, "webkitneedkey", function () {
    protect("", "webkitneedkey");
  });
  listen(document, "loadstart", function (event) {
    if (event.target && event.target.nodeType === Node.ELEMENT_NODE) {
      scanElement(event.target);
    }
  });
  listen(document, "DOMContentLoaded", function () {
    scanTree(document);
  });
  window.addEventListener("pageshow", guarded(function (event) {
    if (!event.persisted) {
      return;
    }
    if (protectedMessage) {
      send(protectedMessage);
      return;
    }
    for (const message of history) {
      send(message);
    }
  }));
  guarded(watchDocument)();
  guarded(watchResources)();
  guarded(scanTree)(document);
})();
