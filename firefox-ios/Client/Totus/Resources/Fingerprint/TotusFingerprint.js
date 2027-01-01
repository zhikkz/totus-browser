/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Gives the pages of a profile the location of its fingerprint settings, or refuses it. It runs in the page's
// content world at document start in every frame, and the same-origin frames a page adds get it as soon as the page
// can reach them, before their own document loads. The app fills in CONFIG; a value it leaves out keeps the real one.
// Replaced functions keep the name, length, property attributes and source text of the functions they replace.
// The time zone is not set here: WebKit sets it for the profile's web content processes, in pages, frames and
// workers alike.
(function () {
  "use strict";

  const CONFIG = __TOTUS_FINGERPRINT_CONFIG__;

  const apply = Reflect.apply;
  const defineProperty = Object.defineProperty;
  const getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
  const setPrototypeOf = Object.setPrototypeOf;
  const objectCreate = Object.create;
  const WeakMapConstructor = WeakMap;
  const weakMapGet = WeakMap.prototype.get;
  const weakMapSet = WeakMap.prototype.set;
  const weakMapHas = WeakMap.prototype.has;
  const regExpTest = RegExp.prototype.test;
  const nativeToString = Function.prototype.toString;
  const FunctionPrototype = Function.prototype;

  const TOKEN = String(CONFIG.token);
  const GEOLOCATION = CONFIG.geolocation && (CONFIG.geolocation.mode === "deny" || CONFIG.geolocation.mode === "fixed")
    ? CONFIG.geolocation : null;

  const FRAME_MARKUP = /<\s*(?:i?frame|object)[\s>/]/i;
  const FRAME_SELECTOR = "iframe,frame,object";

  // Replacement functions, and the source text of what they replace.
  const fakes = new WeakMapConstructor();

  function nullObject(properties) {
    const result = objectCreate(null);
    for (const key in properties) {
      result[key] = properties[key];
    }
    return result;
  }

  function attempt(action, realm) {
    try {
      action(realm);
    } catch (e) {
      // A part the page's browser lacks is left as it is.
    }
  }

  // MARK: - Replacing functions

  function sourceOf(fn) {
    return apply(weakMapHas, fakes, [fn]) ? apply(weakMapGet, fakes, [fn]) : apply(nativeToString, fn, []);
  }

  function copyDescriptor(descriptor) {
    return nullObject(descriptor);
  }

  // A function that calls `body` with the original and the arguments, shaped like `original`: no prototype, not a
  // constructor, the same name and length, a function of the realm.
  function makeFunction(realm, original, body) {
    const name = original.name;
    const holder = {
      [name](...args) {
        return apply(body, this, [original, args]);
      }
    };
    const fn = holder[name];
    defineProperty(fn, "length", nullObject({ value: original.length }));
    if (realm.functionPrototype !== FunctionPrototype) {
      setPrototypeOf(fn, realm.functionPrototype);
    }
    apply(weakMapSet, fakes, [fn, sourceOf(original)]);
    return fn;
  }

  function replaceMethod(realm, object, key, body) {
    const descriptor = object && getOwnPropertyDescriptor(object, key);
    if (!descriptor || typeof descriptor.value !== "function") {
      return null;
    }
    const original = descriptor.value;
    const replacement = copyDescriptor(descriptor);
    replacement.value = makeFunction(realm, original, body);
    defineProperty(object, key, replacement);
    return original;
  }

  function replaceGetter(realm, object, key, body) {
    const descriptor = object && getOwnPropertyDescriptor(object, key);
    if (!descriptor || typeof descriptor.get !== "function") {
      return null;
    }
    const original = descriptor.get;
    const replacement = copyDescriptor(descriptor);
    replacement.get = makeFunction(realm, original, body);
    defineProperty(object, key, replacement);
    return original;
  }

  function replaceSetter(realm, object, key, body) {
    const descriptor = object && getOwnPropertyDescriptor(object, key);
    if (!descriptor || typeof descriptor.set !== "function") {
      return null;
    }
    const original = descriptor.set;
    const replacement = copyDescriptor(descriptor);
    replacement.set = makeFunction(realm, original, body);
    defineProperty(object, key, replacement);
    return original;
  }

  // MARK: - Realms

  function isInstalled(win) {
    try {
      return apply(win.Function.prototype.toString, TOKEN, []) === TOKEN;
    } catch (e) {
      return false;
    }
  }

  function install(win) {
    if (isInstalled(win)) {
      return;
    }
    const realm = { win: win, functionPrototype: win.Function.prototype };
    patchToString(realm);
    attempt(patchGeolocation, realm);
    attempt(patchFrames, realm);
  }

  function patchToString(realm) {
    replaceMethod(realm, realm.win.Function.prototype, "toString", function (original, args) {
      if (this === TOKEN) {
        return TOKEN;
      }
      if (typeof this === "function" && apply(weakMapHas, fakes, [this])) {
        return apply(weakMapGet, fakes, [this]);
      }
      return apply(original, this, args);
    });
  }

  // MARK: - Geolocation

  function patchGeolocation(realm) {
    const win = realm.win;
    const Geolocation = win.Geolocation;
    if (!GEOLOCATION || !Geolocation) {
      return;
    }
    const values = new WeakMapConstructor();
    const setTimeoutInRealm = win.setTimeout;
    const clearTimeoutInRealm = win.clearTimeout;
    const TypeErrorOfRealm = win.TypeError;
    const nowInRealm = win.Date.now;
    const clearWatch = Geolocation.prototype.clearWatch;
    const pending = objectCreate(null);
    let nextWatch = 1;

    // Accessors of the position, coordinates and error prototypes return the values of the objects made here.
    function serveValues(prototype) {
      const keys = prototype ? Reflect.ownKeys(prototype) : [];
      for (let index = 0; index < keys.length; index++) {
        const key = keys[index];
        const descriptor = getOwnPropertyDescriptor(prototype, key);
        if (typeof key !== "string" || !descriptor.get) {
          continue;
        }
        replaceGetter(realm, prototype, key, function (original) {
          const own = apply(weakMapGet, values, [this]);
          return own ? own[key] : apply(original, this, []);
        });
      }
      replaceMethod(realm, prototype, "toJSON", function (original, args) {
        const own = apply(weakMapGet, values, [this]);
        if (!own) {
          return apply(original, this, args);
        }
        const json = new win.Object();
        for (const key in own) {
          const value = own[key];
          json[key] = value && typeof value === "object" ? apply(weakMapGet, values, [value]) && value.toJSON() : value;
        }
        return json;
      });
    }
    serveValues(win.GeolocationPosition && win.GeolocationPosition.prototype);
    serveValues(win.GeolocationCoordinates && win.GeolocationCoordinates.prototype);
    serveValues(win.GeolocationPositionError && win.GeolocationPositionError.prototype);

    function made(prototype, own) {
      const object = objectCreate(prototype);
      apply(weakMapSet, values, [object, own]);
      return object;
    }

    function answer(success, failure) {
      if (GEOLOCATION.mode === "fixed" && win.isSecureContext) {
        const coordinates = made(win.GeolocationCoordinates.prototype, nullObject({
          latitude: +GEOLOCATION.latitude, longitude: +GEOLOCATION.longitude, altitude: null,
          accuracy: +GEOLOCATION.accuracy, altitudeAccuracy: null, heading: null, speed: null
        }));
        const position = made(win.GeolocationPosition.prototype, nullObject({
          coords: coordinates, timestamp: apply(nowInRealm, win.Date, [])
        }));
        apply(success, undefined, [position]);
      } else if (failure) {
        const message = win.isSecureContext ? "User denied Geolocation"
          : "Origin does not have permission to use Geolocation service";
        apply(failure, undefined, [made(win.GeolocationPositionError.prototype, nullObject({ code: 1, message: message }))]);
      }
    }

    function request(name, original, args, watches) {
      apply(clearWatch, this, [0]);
      const success = args[0];
      const failure = args[1];
      if (typeof success !== "function") {
        throw new TypeErrorOfRealm("Argument 1 ('successCallback') to Geolocation." + name + " must be a function");
      }
      if (failure !== undefined && failure !== null && typeof failure !== "function") {
        throw new TypeErrorOfRealm("Argument 2 ('errorCallback') to Geolocation." + name + " must be a function");
      }
      const id = watches ? nextWatch++ : 0;
      const timer = apply(setTimeoutInRealm, win, [function () {
        if (id) {
          delete pending[id];
        }
        answer(success, failure);
      }, 0]);
      if (id) {
        pending[id] = timer;
      }
      return watches ? id : undefined;
    }

    const prototype = Geolocation.prototype;
    replaceMethod(realm, prototype, "getCurrentPosition", function (original, args) {
      apply(request, this, ["getCurrentPosition", original, args, false]);
    });
    replaceMethod(realm, prototype, "watchPosition", function (original, args) {
      return apply(request, this, ["watchPosition", original, args, true]);
    });
    replaceMethod(realm, prototype, "clearWatch", function (original, args) {
      const id = +args[0] | 0;
      if (pending[id] !== undefined) {
        apply(clearTimeoutInRealm, win, [pending[id]]);
        delete pending[id];
      }
      return apply(original, this, args);
    });

    const Permissions = win.Permissions;
    const PermissionStatus = win.PermissionStatus;
    if (Permissions && PermissionStatus) {
      const states = new WeakMapConstructor();
      const then = win.Promise.prototype.then;
      const state = GEOLOCATION.mode === "fixed" ? "granted" : "denied";
      replaceGetter(realm, PermissionStatus.prototype, "state", function (original) {
        const value = apply(original, this, []);
        return apply(weakMapHas, states, [this]) ? apply(weakMapGet, states, [this]) : value;
      });
      replaceMethod(realm, Permissions.prototype, "query", function (original, args) {
        const promise = apply(original, this, args);
        const descriptor = args[0];
        if (!descriptor || typeof descriptor !== "object" || descriptor.name !== "geolocation") {
          return promise;
        }
        return apply(then, promise, [function (status) {
          apply(weakMapSet, states, [status, state]);
          return status;
        }]);
      });
    }
  }

  // MARK: - Frames

  function patchFrames(realm) {
    const win = realm.win;
    const frameTypes = [win.HTMLIFrameElement, win.HTMLFrameElement, win.HTMLObjectElement];
    const frameNames = ["iframe", "frame", "object"];
    const contentDocuments = objectCreate(null);
    for (let index = 0; index < frameTypes.length; index++) {
      const prototype = frameTypes[index] && frameTypes[index].prototype;
      const documentDescriptor = prototype && getOwnPropertyDescriptor(prototype, "contentDocument");
      if (!documentDescriptor) {
        continue;
      }
      contentDocuments[frameNames[index]] = documentDescriptor.get;
      replaceGetter(realm, prototype, "contentWindow", function (original) {
        installInFrame(this, documentDescriptor.get);
        return apply(original, this, []);
      });
      replaceGetter(realm, prototype, "contentDocument", function (original) {
        installInFrame(this, original);
        return apply(original, this, []);
      });
    }
    const defaultView = getOwnPropertyDescriptor(win.Document.prototype, "defaultView").get;
    const nodeType = getOwnPropertyDescriptor(win.Node.prototype, "nodeType").get;
    const localName = getOwnPropertyDescriptor(win.Element.prototype, "localName").get;
    const parentNode = getOwnPropertyDescriptor(win.Node.prototype, "parentNode").get;
    const elementQuery = win.Element.prototype.querySelectorAll;
    const documentQuery = win.Document.prototype.querySelectorAll;
    const fragmentQuery = win.DocumentFragment.prototype.querySelectorAll;

    function installInFrame(frame, contentDocument) {
      try {
        const frameDocument = apply(contentDocument, frame, []);
        const frameWindow = frameDocument && apply(defaultView, frameDocument, []);
        if (frameWindow) {
          install(frameWindow);
        }
      } catch (e) {
        // A frame of another origin gets the script when its document loads.
      }
    }

    function installInFrames(list) {
      for (let index = 0; list && index < list.length; index++) {
        const frame = list[index];
        const contentDocument = contentDocuments[apply(localName, frame, [])];
        if (contentDocument) {
          installInFrame(frame, contentDocument);
        }
      }
    }

    // The frames in `node` and below, collected before it is inserted: a fragment is empty afterwards.
    function framesIn(node) {
      try {
        const type = apply(nodeType, node, []);
        if (type === 1) {
          const name = apply(localName, node, []);
          if (name === "iframe" || name === "frame" || name === "object") {
            return [node];
          }
          const found = apply(elementQuery, node, [FRAME_SELECTOR]);
          return found.length ? found : null;
        }
        if (type === 11) {
          const found = apply(fragmentQuery, node, [FRAME_SELECTOR]);
          return found.length ? found : null;
        }
      } catch (e) {
        // Not a node: the original reports it.
      }
      return null;
    }

    function framesBelow(node) {
      try {
        const type = apply(nodeType, node, []);
        if (type === 9) {
          return apply(documentQuery, node, [FRAME_SELECTOR]);
        }
        if (type === 11) {
          return apply(fragmentQuery, node, [FRAME_SELECTOR]);
        }
        return apply(elementQuery, node, [FRAME_SELECTOR]);
      } catch (e) {
        return null;
      }
    }

    function insertsNodes(object, key, nodeIndexes) {
      replaceMethod(realm, object, key, function (original, args) {
        let frames = null;
        const count = nodeIndexes === null ? args.length : nodeIndexes.length;
        for (let index = 0; index < count; index++) {
          const found = framesIn(args[nodeIndexes === null ? index : nodeIndexes[index]]);
          if (found) {
            frames = frames || [];
            for (let item = 0; item < found.length; item++) {
              frames[frames.length] = found[item];
            }
          }
        }
        const result = apply(original, this, args);
        if (frames) {
          installInFrames(frames);
        }
        return result;
      });
    }
    const NodePrototype = win.Node.prototype;
    insertsNodes(NodePrototype, "appendChild", [0]);
    insertsNodes(NodePrototype, "insertBefore", [0]);
    insertsNodes(NodePrototype, "replaceChild", [0]);
    const variadic = ["append", "prepend", "after", "before", "replaceWith", "replaceChildren"];
    const holders = [win.Element.prototype, win.Document.prototype, win.DocumentFragment.prototype,
      win.CharacterData && win.CharacterData.prototype, win.DocumentType && win.DocumentType.prototype];
    for (let holder = 0; holder < holders.length; holder++) {
      for (let index = 0; index < variadic.length; index++) {
        if (holders[holder] && getOwnPropertyDescriptor(holders[holder], variadic[index])) {
          insertsNodes(holders[holder], variadic[index], null);
        }
      }
    }
    insertsNodes(win.Element.prototype, "insertAdjacentElement", [1]);

    // Markup with a frame in it: after it is parsed, the frames of the node it went into.
    function writesMarkup(markupIndex, scope) {
      return function (original, args) {
        let hasFrame = false;
        for (let index = markupIndex; index < args.length && !hasFrame; index++) {
          const markup = args[index];
          hasFrame = typeof markup === "string" ? apply(regExpTest, FRAME_MARKUP, [markup])
            : markup !== null && markup !== undefined;
        }
        const container = hasFrame ? scope(this) : null;
        const result = apply(original, this, args);
        if (container) {
          installInFrames(framesBelow(container));
        }
        return result;
      };
    }
    function self(node) {
      return node;
    }
    function parentOrSelf(node) {
      try {
        return apply(parentNode, node, []) || node;
      } catch (e) {
        return null;
      }
    }
    const markupSetters = [[win.Element.prototype, "innerHTML", self], [win.Element.prototype, "outerHTML", parentOrSelf],
      [win.ShadowRoot && win.ShadowRoot.prototype, "innerHTML", self]];
    for (let index = 0; index < markupSetters.length; index++) {
      const entry = markupSetters[index];
      replaceSetter(realm, entry[0], entry[1], writesMarkup(0, entry[2]));
    }
    replaceMethod(realm, win.Element.prototype, "insertAdjacentHTML", writesMarkup(1, parentOrSelf));
    replaceMethod(realm, win.Element.prototype, "setHTMLUnsafe", writesMarkup(0, self));
    replaceMethod(realm, win.ShadowRoot && win.ShadowRoot.prototype, "setHTMLUnsafe", writesMarkup(0, self));
    replaceMethod(realm, win.Document.prototype, "write", writesMarkup(0, self));
    replaceMethod(realm, win.Document.prototype, "writeln", writesMarkup(0, self));

    // Frames the parser makes are reached through window[index] as well: they get the script before the next
    // script of the page runs, until the document is parsed.
    const frameDocument = win.document;
    if (frameDocument.readyState !== "loading") {
      installInFrames(framesBelow(frameDocument));
      return;
    }
    const observer = new win.MutationObserver(function (records) {
      for (let index = 0; index < records.length; index++) {
        const added = records[index].addedNodes;
        for (let item = 0; item < added.length; item++) {
          installInFrames(framesIn(added[item]));
        }
      }
    });
    observer.observe(frameDocument, nullObject({ childList: true, subtree: true }));
    frameDocument.addEventListener("DOMContentLoaded", function () {
      observer.disconnect();
      installInFrames(framesBelow(frameDocument));
    }, nullObject({ once: true }));
  }

  install(window);
})();
