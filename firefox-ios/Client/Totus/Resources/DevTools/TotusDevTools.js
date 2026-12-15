/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Starts Eruda in the page's content world. The app fills in the placeholders: a random property name, the
// options and Eruda's source. Eruda is loaded as a CommonJS module, so it never sets `window.eruda`; the only
// global is the non-enumerable property named NAME, which holds the API the app calls. `destroy` removes Eruda
// and that property, and reports what Eruda replaced in the page and could not be put back.
(function () {
  var NAME = "__TOTUS_DEVTOOLS_NAME__";
  var OPTIONS = __TOTUS_DEVTOOLS_OPTIONS__;
  // Snippets that load plugins from a CDN; their loader is disabled in the bundled Eruda as well.
  var REMOTE_SNIPPETS = [
    "Load Vue Plugin", "Load Monitor Plugin", "Load Features Plugin", "Load Timing Plugin", "Load Code Plugin",
    "Load Benchmark Plugin", "Load Geolocation Plugin", "Load Orientation Plugin", "Load Touches Plugin"
  ];
  var MAX_RESOURCES = 500;
  var INERT_STYLE_TYPE = "text/x-totus-adopted";
  var FONT_DATA = /url\(["']?data:[^,"')]*;base64,([A-Za-z0-9+/=]+)["']?\)/;
  var CONSOLE_METHODS = [
    "log", "info", "warn", "error", "debug", "dir", "dirxml", "table", "group", "groupCollapsed", "groupEnd", "clear",
    "count", "countReset", "assert", "time", "timeLog", "timeEnd", "trace"
  ];

  if (window.top !== window) {
    return;
  }
  if (Object.prototype.hasOwnProperty.call(window, NAME)) {
    if (OPTIONS.show) {
      window[NAME].show();
    }
    return;
  }

  var eruda = null;
  var documentResponse = null;
  var resources = [];
  var totusTool = null;
  var stylesBlocked = false;
  var loadedFonts = new Set();
  var addedFonts = [];
  var resourceObserver = null;
  // What start() added to the page and the page globals as they were before and after it, for destroy().
  var started = null;
  var destroyed = false;

  function loadEruda() {
    var module = { exports: {} };
    (function (module, exports, define) {
      /*__ERUDA__*/
    })(module, module.exports, undefined);
    return module.exports;
  }

  function element(tag, className, text) {
    var node = document.createElement(tag);
    if (className) {
      node.className = className;
    }
    if (text !== undefined) {
      node.textContent = String(text);
    }
    return node;
  }

  function table(rows) {
    var result = element("table", "totus-table");
    rows.forEach(function (row) {
      var tr = element("tr");
      tr.appendChild(element("th", "", row[0]));
      tr.appendChild(element("td", "", row[1]));
      result.appendChild(tr);
    });
    return result;
  }

  function formatSize(bytes) {
    if (typeof bytes !== "number" || bytes <= 0) {
      return "";
    }
    return bytes < 1024 ? bytes + " B" : (bytes / 1024).toFixed(1) + " KB";
  }

  function render() {
    if (!totusTool || !totusTool.container) {
      return;
    }
    var strings = OPTIONS.strings;
    var container = totusTool.container;
    container.textContent = "";

    container.appendChild(element("h2", "totus-heading", strings.document));
    if (documentResponse) {
      var rows = [
        [strings.url, documentResponse.url],
        [strings.status, documentResponse.status],
        [strings.mimeType, documentResponse.mimeType || ""]
      ];
      Object.keys(documentResponse.headers || {}).sort().forEach(function (name) {
        rows.push([name, documentResponse.headers[name]]);
      });
      container.appendChild(table(rows));
    } else {
      container.appendChild(element("p", "totus-note", strings.noDocument));
    }

    container.appendChild(element("h2", "totus-heading", strings.resources + " (" + resources.length + ")"));
    container.appendChild(element("p", "totus-note", strings.bodiesUnavailable));
    var list = element("table", "totus-table totus-resources");
    var header = element("tr");
    [strings.type, strings.status, strings.size, strings.time, strings.url].forEach(function (title) {
      header.appendChild(element("th", "", title));
    });
    list.appendChild(header);
    resources.slice().reverse().forEach(function (entry) {
      var row = element("tr");
      row.appendChild(element("td", "", entry.initiatorType));
      row.appendChild(element("td", "", entry.responseStatus || ""));
      row.appendChild(element("td", "", formatSize(entry.transferSize || entry.encodedBodySize)));
      row.appendChild(element("td", "", Math.round(entry.duration) + " ms"));
      row.appendChild(element("td", "totus-url", entry.name));
      list.appendChild(row);
    });
    container.appendChild(list);
  }

  function observeResources() {
    if (typeof PerformanceObserver !== "function") {
      return;
    }
    try {
      resourceObserver = new PerformanceObserver(function (entryList) {
        entryList.getEntries().forEach(function (entry) {
          if (resources.length < MAX_RESOURCES) {
            resources.push(entry);
          }
        });
        if (totusTool && totusTool.visible) {
          render();
        }
      });
      resourceObserver.observe({ type: "resource", buffered: true });
    } catch (error) {
      // Resource timing is unavailable; the panel stays empty.
    }
  }

  function addTotusTool() {
    var Tool = eruda.Tool;
    var TotusTool = Tool.extend({
      name: OPTIONS.strings.panel,
      init: function ($el) {
        this.callSuper(Tool, "init", arguments);
        this.container = $el.get(0);
        this.container.classList.add("totus-panel");
        this.visible = false;
      },
      show: function () {
        this.visible = true;
        render();
        return this.callSuper(Tool, "show", arguments);
      },
      hide: function () {
        this.visible = false;
        return this.callSuper(Tool, "hide", arguments);
      }
    });
    totusTool = new TotusTool();
    eruda.add(totusTool);
    var sheet = [
      ".totus-panel { overflow: auto; padding: 8px; font-size: 12px; }",
      ".totus-heading { font-size: 13px; font-weight: 600; margin: 12px 0 6px; }",
      ".totus-note { opacity: 0.7; margin: 0 0 6px; }",
      ".totus-table { border-collapse: collapse; width: 100%; }",
      ".totus-table th, .totus-table td { text-align: left; vertical-align: top; padding: 2px 6px;",
      "  border-bottom: 1px solid rgba(128, 128, 128, 0.25); word-break: break-all; }",
      ".totus-table th { white-space: nowrap; font-weight: 600; }"
    ].join("\n");
    eruda.util.evalCss(sheet);
  }

  // The policy may block fonts in data: URLs too, so the @font-face rules of adopted sheets are replaced by fonts
  // made from the decoded data, which are not fetched.
  function loadFonts(sheet) {
    if (typeof FontFace !== "function" || !document.fonts) {
      return;
    }
    for (var index = sheet.cssRules.length - 1; index >= 0; index--) {
      var rule = sheet.cssRules[index];
      var match = rule instanceof CSSFontFaceRule && FONT_DATA.exec(rule.style.getPropertyValue("src"));
      if (!match) {
        continue;
      }
      var family = rule.style.getPropertyValue("font-family").replace(/^["']|["']$/g, "");
      try {
        if (!loadedFonts.has(family)) {
          var binary = atob(match[1]);
          var bytes = new Uint8Array(binary.length);
          for (var offset = 0; offset < binary.length; offset++) {
            bytes[offset] = binary.charCodeAt(offset);
          }
          var face = new FontFace(family, bytes.buffer, {
            style: rule.style.getPropertyValue("font-style") || "normal",
            weight: rule.style.getPropertyValue("font-weight") || "normal"
          });
          document.fonts.add(face);
          addedFonts.push(face);
          loadedFonts.add(family);
        }
        sheet.deleteRule(index);
      } catch (error) {
        // The rule stays, and the font loads if the policy allows it.
      }
    }
  }

  // Strict Content Security Policies block <style> elements and style attributes, Eruda's included. Constructed
  // style sheets and the CSSOM are not subject to CSP, so a <style> that was blocked (it has no sheet) is adopted by
  // `root` as a constructed style sheet, and a style attribute that was not applied is applied again through
  // `element.style`. Eruda reads computed styles while it starts and fills a <style> after inserting it, so styles
  // inserted through a hooked node, and text later set on them, are adopted synchronously.
  function styleRepairer(root) {
    var canAdopt = typeof CSSStyleSheet === "function" && "adoptedStyleSheets" in root;
    var textProperties = [
      ["textContent", Object.getOwnPropertyDescriptor(Node.prototype, "textContent")],
      ["innerText", Object.getOwnPropertyDescriptor(HTMLElement.prototype, "innerText")],
      ["innerHTML", Object.getOwnPropertyDescriptor(Element.prototype, "innerHTML")]
    ];
    var adopted = new WeakMap();
    var applied = new WeakMap();
    var watched = new WeakSet();
    var ownSheets = new WeakSet();

    // Fonts are taken out of a sheet before it is adopted; once adopted, rules for fonts in use start loading.
    function sheetFor(text) {
      var sheet = new CSSStyleSheet();
      sheet.replaceSync(text);
      loadFonts(sheet);
      ownSheets.add(sheet);
      return sheet;
    }

    function adopt(style) {
      if (adopted.has(style)) {
        var previous = adopted.get(style);
        try {
          var replacement = sheetFor(style.textContent);
          adopted.set(style, replacement);
          root.adoptedStyleSheets = root.adoptedStyleSheets.map(function (item) {
            return item === previous ? replacement : item;
          });
        } catch (error) {
          // The previous rules stay.
        }
        return;
      }
      if (!canAdopt || style.sheet || !style.isConnected) {
        return;
      }
      if (style.type === "" || style.type === "text/css") {
        stylesBlocked = true;
        style.type = INERT_STYLE_TYPE;
      }
      try {
        var sheet = sheetFor(style.textContent);
        adopted.set(style, sheet);
        root.adoptedStyleSheets = root.adoptedStyleSheets.concat([sheet]);
      } catch (error) {
        canAdopt = false;
      }
    }

    function forget(style) {
      var sheet = adopted.get(style);
      if (sheet && !style.isConnected) {
        adopted.delete(style);
        root.adoptedStyleSheets = root.adoptedStyleSheets.filter(function (item) {
          return item !== sheet;
        });
      }
    }

    function watchText(style) {
      if (watched.has(style)) {
        return;
      }
      watched.add(style);
      textProperties.forEach(function (property) {
        var descriptor = property[1];
        if (!descriptor || !descriptor.set) {
          return;
        }
        Object.defineProperty(style, property[0], {
          configurable: true,
          get: function () {
            return descriptor.get.call(style);
          },
          set: function (value) {
            descriptor.set.call(style, value);
            adopt(style);
          }
        });
      });
    }

    function repairStyle(style) {
      watchText(style);
      adopt(style);
    }

    function applyAttribute(node) {
      var value = node.getAttribute("style");
      if (value && node.style.cssText === "" && applied.get(node) !== value) {
        node.style.cssText = value;
        applied.set(node, node.getAttribute("style"));
      }
    }

    function repair(node) {
      if (!node || node.nodeType !== Node.ELEMENT_NODE && node.nodeType !== Node.DOCUMENT_FRAGMENT_NODE) {
        return;
      }
      if (node.nodeName === "STYLE") {
        repairStyle(node);
      }
      if (node.nodeType === Node.ELEMENT_NODE && node.hasAttribute("style")) {
        applyAttribute(node);
      }
      Array.prototype.forEach.call(node.querySelectorAll("style"), repairStyle);
      Array.prototype.forEach.call(node.querySelectorAll("[style]"), applyAttribute);
    }

    // Makes nodes inserted into `target` through `appendChild` and `insertBefore` repaired at once, and adds them
    // to `inserted` if given. Returns a function that removes the hooks.
    function hook(target, inserted) {
      var methods = ["appendChild", "insertBefore"];
      methods.forEach(function (method) {
        var original = Node.prototype[method];
        target[method] = function (node) {
          // Once a <style> was blocked, it and the next ones get a type that WebKit neither applies nor checks
          // against the policy, so that changes to them are not reported to the page as violations.
          if (stylesBlocked && node && node.nodeName === "STYLE") {
            node.type = INERT_STYLE_TYPE;
          }
          var result = original.apply(target, arguments);
          if (inserted) {
            inserted.push(node);
          }
          repair(node);
          return result;
        };
      });
      return function () {
        methods.forEach(function (method) {
          delete target[method];
        });
      };
    }

    function observe() {
      new MutationObserver(function (records) {
        records.forEach(function (record) {
          if (record.type === "attributes") {
            applyAttribute(record.target);
          } else if (record.type === "characterData") {
            var parent = record.target.parentNode;
            if (parent && parent.nodeName === "STYLE") {
              adopt(parent);
            }
          } else {
            Array.prototype.forEach.call(record.addedNodes, repair);
            Array.prototype.forEach.call(record.removedNodes, function (node) {
              if (node.nodeName === "STYLE") {
                forget(node);
              }
            });
            if (record.target.nodeName === "STYLE") {
              adopt(record.target);
            }
          }
        });
      }).observe(root, {
        childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["style"]
      });
    }

    // Takes the sheets adopted for `root` out of it.
    function release() {
      if (canAdopt || "adoptedStyleSheets" in root) {
        root.adoptedStyleSheets = root.adoptedStyleSheets.filter(function (sheet) {
          return !ownSheets.has(sheet);
        });
      }
    }

    return { hook: hook, observe: observe, repair: repair, release: release };
  }

  // Eruda keeps its settings in localStorage. While it loads and starts, both storages are swapped for
  // in-memory ones, so it never writes to the site's storage; its panels still read the site's storage.
  function memoryStorage() {
    var items = new Map();
    return {
      get length() {
        return items.size;
      },
      key: function (index) {
        return Array.from(items.keys())[index] || null;
      },
      getItem: function (key) {
        return items.has(String(key)) ? items.get(String(key)) : null;
      },
      setItem: function (key, value) {
        items.set(String(key), String(value));
      },
      removeItem: function (key) {
        items.delete(String(key));
      },
      clear: function () {
        items.clear();
      }
    };
  }

  function withMemoryStorage(callback) {
    var names = ["localStorage", "sessionStorage"];
    var saved = names.map(function (name) {
      return Object.getOwnPropertyDescriptor(window, name);
    });
    names.forEach(function (name, index) {
      if (saved[index] && saved[index].configurable) {
        var storage = memoryStorage();
        Object.defineProperty(window, name, {
          configurable: true,
          enumerable: saved[index].enumerable,
          get: function () {
            return storage;
          }
        });
      }
    });
    try {
      return callback();
    } finally {
      names.forEach(function (name, index) {
        if (saved[index] && saved[index].configurable) {
          Object.defineProperty(window, name, saved[index]);
        }
      });
    }
  }

  // The page globals Eruda may replace while it runs, with their values now.
  function pageGlobals() {
    var entries = CONSOLE_METHODS.map(function (name) {
      return ["console." + name, console, name];
    });
    entries.push(
      ["fetch", window, "fetch"], ["XMLHttpRequest", window, "XMLHttpRequest"], ["WebSocket", window, "WebSocket"],
      ["onerror", window, "onerror"], ["history.pushState", history, "pushState"],
      ["history.replaceState", history, "replaceState"]
    );
    ["open", "send", "setRequestHeader"].forEach(function (name) {
      entries.push(["XMLHttpRequest.prototype." + name, XMLHttpRequest.prototype, name]);
    });
    return entries.map(function (entry) {
      return { name: entry[0], target: entry[1], key: entry[2], before: entry[1][entry[2]] };
    });
  }

  function start() {
    if (eruda || destroyed) {
      return;
    }
    var globals = pageGlobals();
    var headNodes = [];
    // Eruda's own container has the id "eruda", which would make `window.eruda` name it.
    var container = document.createElement("div");
    container.style.all = "initial";
    document.documentElement.appendChild(container);
    var dark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
    // While Eruda loads and starts, the shadow roots it attaches (its own and the element highlighter's) and the
    // document's head, where it puts its icon font, are repaired.
    var attachShadow = Element.prototype.attachShadow;
    Element.prototype.attachShadow = function () {
      var root = attachShadow.apply(this, arguments);
      var repairer = styleRepairer(root);
      repairer.hook(root);
      repairer.observe();
      return root;
    };
    var documentRepairer = styleRepairer(document);
    var unhookHead = documentRepairer.hook(document.head, headNodes);
    try {
      withMemoryStorage(function () {
        eruda = loadEruda();
        eruda.init({
          container: container,
          useShadowDom: true,
          autoScale: true,
          defaults: { theme: dark ? "Dark" : "Light" }
        });
      });
    } finally {
      Element.prototype.attachShadow = attachShadow;
      unhookHead();
    }
    var snippets = eruda.get("snippets");
    REMOTE_SNIPPETS.forEach(function (name) {
      try {
        snippets.remove(name);
      } catch (error) {
        // Not in this version of Eruda.
      }
    });
    container.removeAttribute("id");
    addTotusTool();
    observeResources();
    if (!OPTIONS.entryButton) {
      eruda.get("entryBtn").hide();
    }
    globals.forEach(function (entry) {
      entry.after = entry.target[entry.key];
    });
    started = { container: container, headNodes: headNodes, repairer: documentRepairer, globals: globals };
  }

  // Removes Eruda, what it added to the page and the API. A page global that still holds what Eruda put there
  // when it started is put back; Eruda's own restore puts back bound copies of the console methods, not the
  // originals. One that is still not what it was before (Eruda replaced it later, or the page wrapped Eruda's)
  // is reported, and the page should be reloaded.
  function destroy() {
    destroyed = true;
    var leftovers = [];
    var current = started ? started.globals.map(function (entry) {
      return entry.target[entry.key];
    }) : [];
    if (eruda) {
      try {
        eruda.destroy();
      } catch (error) {
        leftovers.push("eruda.destroy: " + error);
      }
      eruda = null;
      totusTool = null;
    }
    if (resourceObserver) {
      resourceObserver.disconnect();
      resourceObserver = null;
    }
    resources = [];
    if (started) {
      started.container.remove();
      started.headNodes.forEach(function (node) {
        if (node.parentNode) {
          node.parentNode.removeChild(node);
        }
      });
      started.repairer.release();
      started.globals.forEach(function (entry, index) {
        if (current[index] === entry.after && entry.target[entry.key] !== entry.before) {
          try {
            entry.target[entry.key] = entry.before;
          } catch (error) {
            // Reported below.
          }
        }
        if (entry.target[entry.key] !== entry.before) {
          leftovers.push(entry.name);
        }
      });
      started = null;
    }
    addedFonts.forEach(function (face) {
      document.fonts.delete(face);
    });
    addedFonts = [];
    delete window[NAME];
    return { clean: leftovers.length === 0, leftovers: leftovers };
  }

  // Runs `callback` once the document has a head, which Eruda needs; scripts injected at document start run
  // before it exists. Documents that are not HTML never get one.
  function whenHeadExists(callback) {
    if (document.head) {
      callback();
      return;
    }
    var observer = new MutationObserver(function () {
      var root = document.documentElement;
      if (document.head || root && root.namespaceURI !== "http://www.w3.org/1999/xhtml") {
        observer.disconnect();
        if (document.head) {
          callback();
        }
      }
    });
    observer.observe(document, { childList: true, subtree: true });
  }

  var api = Object.freeze({
    show: function () {
      whenHeadExists(function () {
        start();
        eruda.show();
      });
    },
    hide: function () {
      if (eruda) {
        eruda.hide();
      }
    },
    toggle: function () {
      whenHeadExists(function () {
        start();
        eruda.get().toggle();
      });
    },
    setDocument: function (response) {
      documentResponse = response;
      render();
    },
    isStarted: function () {
      return eruda !== null;
    },
    destroy: destroy
  });
  // Configurable, so that destroy() can take it out.
  Object.defineProperty(window, NAME, { value: api, enumerable: false, configurable: true, writable: false });

  if (OPTIONS.show) {
    api.show();
  } else {
    whenHeadExists(start);
  }
})();
