/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Gives the pages of a profile the values of its fingerprint settings. It runs in the page's content world at
// document start in every frame, and the same-origin frames a page adds get it as soon as the page can reach
// them, before their own document loads. The app fills in CONFIG; a value it leaves out keeps the real one.
// Replaced functions keep the name, length, property attributes and source text of the functions they replace.
// Workers and service workers read the real values.
(function () {
  "use strict";

  const CONFIG = __TOTUS_FINGERPRINT_CONFIG__;

  const apply = Reflect.apply;
  const construct = Reflect.construct;
  const defineProperty = Object.defineProperty;
  const getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
  const getPrototypeOf = Object.getPrototypeOf;
  const setPrototypeOf = Object.setPrototypeOf;
  const objectCreate = Object.create;
  const freeze = Object.freeze;
  const imul = Math.imul;
  const floor = Math.floor;
  const trunc = Math.trunc;
  const abs = Math.abs;
  const ProxyConstructor = Proxy;
  const WeakMapConstructor = WeakMap;
  const weakMapGet = WeakMap.prototype.get;
  const weakMapSet = WeakMap.prototype.set;
  const weakMapHas = WeakMap.prototype.has;
  const MapConstructor = Map;
  const mapGet = Map.prototype.get;
  const mapSet = Map.prototype.set;
  const mapClear = Map.prototype.clear;
  const mapSize = getOwnPropertyDescriptor(Map.prototype, "size").get;
  const regExpTest = RegExp.prototype.test;
  const regExpExec = RegExp.prototype.exec;
  const nativeToString = Function.prototype.toString;
  const FunctionPrototype = Function.prototype;
  const typedArrayTag = getOwnPropertyDescriptor(getPrototypeOf(Uint8Array.prototype), Symbol.toStringTag).get;

  const DateConstructor = Date;
  const dateNow = Date.now;
  const dateParse = Date.parse;
  const dateUTC = Date.UTC;
  const dateGetTime = Date.prototype.getTime;
  const dateSetTime = Date.prototype.setTime;
  const dateGetTimezoneOffset = Date.prototype.getTimezoneOffset;
  const getUTCFullYear = Date.prototype.getUTCFullYear;
  const getUTCMonth = Date.prototype.getUTCMonth;
  const getUTCDate = Date.prototype.getUTCDate;
  const getUTCDay = Date.prototype.getUTCDay;
  const getUTCHours = Date.prototype.getUTCHours;
  const getUTCMinutes = Date.prototype.getUTCMinutes;
  const getUTCSeconds = Date.prototype.getUTCSeconds;
  const getUTCMilliseconds = Date.prototype.getUTCMilliseconds;
  const setUTCFullYear = Date.prototype.setUTCFullYear;
  const setUTCMonth = Date.prototype.setUTCMonth;
  const setUTCDate = Date.prototype.setUTCDate;
  const setUTCHours = Date.prototype.setUTCHours;
  const setUTCMinutes = Date.prototype.setUTCMinutes;
  const setUTCSeconds = Date.prototype.setUTCSeconds;
  const setUTCMilliseconds = Date.prototype.setUTCMilliseconds;
  const DateTimeFormat = Intl.DateTimeFormat;
  const formatToParts = Intl.DateTimeFormat.prototype.formatToParts;
  const resolvedOptions = Intl.DateTimeFormat.prototype.resolvedOptions;
  const getCanonicalLocales = Intl.getCanonicalLocales;

  const TOKEN = String(CONFIG.token);
  const SEED = CONFIG.seed >>> 0;
  const CONCURRENCY = typeof CONFIG.hardwareConcurrency === "number" ? CONFIG.hardwareConcurrency : null;
  const LANGUAGES = validLanguages(CONFIG.languages);
  const LANGUAGE = LANGUAGES ? LANGUAGES[0] : null;
  const ZONE = validZone(CONFIG.timeZone);
  const WEBGL_VENDOR = typeof CONFIG.webGLVendor === "string" ? CONFIG.webGLVendor : null;
  const WEBGL_RENDERER = typeof CONFIG.webGLRenderer === "string" ? CONFIG.webGLRenderer : null;
  const GEOLOCATION = CONFIG.geolocation && (CONFIG.geolocation.mode === "deny" || CONFIG.geolocation.mode === "fixed")
    ? CONFIG.geolocation : null;

  const CANVAS_SALT = mix(SEED, 0x43414e56);
  const WEBGL_SALT = mix(SEED, 0x5745424c);
  const AUDIO_SALT = mix(SEED, 0x41554449);
  const AUDIO_NOISE = 9.5367431640625e-7;
  const MAX_TIME = 8.64e15;
  const DAY = 86400000;
  const DAYS = freeze(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]);
  const MONTHS = freeze(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]);
  const ISO_DATE_ONLY = /^\s*[+-]?\d{4,6}(?:-\d\d(?:-\d\d)?)?\s*$/;
  const ISO_LOCAL = /^\s*([+-]\d{6}|\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)(?::(\d\d)(?:[.,](\d+))?)?\s*$/;
  const OFFSET_NAME = /^(?:GMT|UTC)(?:[+-]|$)/;
  const ZONE_GIVEN =
    /\b(?:GMT|UTC|UT|[ECMP][SD]T)\b|\dZ\b|\d\d:\d\d(?::\d\d(?:[.,]\d+)?)?\s*(?:[AP]M\s*)?[+-]\d\d(?::?\d\d)?\b/i;
  const FRAME_MARKUP = /<\s*(?:i?frame|object)[\s>/]/i;
  const FRAME_SELECTOR = "iframe,frame,object";

  // Replacement functions and proxies, and the source text of what they replace.
  const fakes = new WeakMapConstructor();
  // Canvases and the context the page asked for.
  const contexts = new WeakMapConstructor();

  function nullObject(properties) {
    const result = objectCreate(null);
    for (const key in properties) {
      result[key] = properties[key];
    }
    return result;
  }

  function validLanguages(value) {
    if (!value || typeof value.length !== "number" || value.length === 0) {
      return null;
    }
    try {
      const list = apply(getCanonicalLocales, Intl, [value]);
      return list.length ? freeze(list) : null;
    } catch (e) {
      return null;
    }
  }

  function validZone(value) {
    if (typeof value !== "string" || !value) {
      return null;
    }
    try {
      return apply(resolvedOptions, new DateTimeFormat("en-US", { timeZone: value }), []).timeZone;
    } catch (e) {
      return null;
    }
  }

  function mix(a, b) {
    let h = imul(a ^ imul(b, 0x9e3779b1), 0x85ebca6b);
    h ^= h >>> 13;
    h = imul(h, 0xc2b2ae35);
    h ^= h >>> 16;
    return h >>> 0;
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

  // Puts a proxy of the constructor in its place, and in its prototype's `constructor`.
  function replaceConstructor(object, key, handler) {
    const descriptor = object && getOwnPropertyDescriptor(object, key);
    if (!descriptor || typeof descriptor.value !== "function") {
      return null;
    }
    const target = descriptor.value;
    const proxy = new ProxyConstructor(target, handler);
    apply(weakMapSet, fakes, [proxy, sourceOf(target)]);
    const replacement = copyDescriptor(descriptor);
    replacement.value = proxy;
    defineProperty(object, key, replacement);
    const prototype = target.prototype;
    const constructorDescriptor = prototype && getOwnPropertyDescriptor(prototype, "constructor");
    if (constructorDescriptor && constructorDescriptor.value === target) {
      const constructorReplacement = copyDescriptor(constructorDescriptor);
      constructorReplacement.value = proxy;
      defineProperty(prototype, "constructor", constructorReplacement);
    }
    return proxy;
  }

  function argumentList(args, count) {
    const list = objectCreate(null);
    const length = args.length > count ? args.length : count;
    for (let index = 0; index < length; index++) {
      list[index] = args[index];
    }
    list.length = length;
    return list;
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
    attempt(patchNavigator, realm);
    attempt(patchLocales, realm);
    attempt(patchDate, realm);
    attempt(patchTemporal, realm);
    attempt(patchCanvas, realm);
    attempt(patchWebGL, realm);
    attempt(patchAudio, realm);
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

  // MARK: - Navigator

  function patchNavigator(realm) {
    const win = realm.win;
    const prototype = win.Navigator && win.Navigator.prototype;
    if (CONCURRENCY !== null) {
      replaceGetter(realm, prototype, "hardwareConcurrency", function (original) {
        apply(original, this, []);
        return CONCURRENCY;
      });
    }
    if (LANGUAGE !== null) {
      const ArrayOfRealm = win.Array;
      const arrayOf = win.Array.of;
      const freezeInRealm = win.Object.freeze;
      replaceGetter(realm, prototype, "language", function (original) {
        apply(original, this, []);
        return LANGUAGE;
      });
      // WebKit lists only the first language, in a new frozen array each time.
      replaceGetter(realm, prototype, "languages", function (original) {
        apply(original, this, []);
        return apply(freezeInRealm, null, [apply(arrayOf, ArrayOfRealm, [LANGUAGE])]);
      });
    }
  }

  // MARK: - Languages and time zone in Intl

  function zonedOptions(options) {
    if (options === undefined) {
      return nullObject({ timeZone: ZONE });
    }
    if (options === null || (typeof options !== "object" && typeof options !== "function")) {
      return options;
    }
    if (options.timeZone !== undefined) {
      return options;
    }
    const result = objectCreate(options);
    defineProperty(result, "timeZone", nullObject({ value: ZONE, writable: true, enumerable: true, configurable: true }));
    return result;
  }

  // The arguments with the profile's languages for missing locales and, if `zoned`, its time zone for a missing
  // time zone option.
  function localizedArguments(args, localesIndex, optionsIndex, zoned) {
    const list = argumentList(args, zoned && ZONE ? optionsIndex + 1 : localesIndex + 1);
    if (LANGUAGES && list[localesIndex] === undefined) {
      list[localesIndex] = LANGUAGES;
    }
    if (zoned && ZONE) {
      list[optionsIndex] = zonedOptions(list[optionsIndex]);
    }
    return list;
  }

  function patchLocales(realm) {
    const win = realm.win;
    const IntlOfRealm = win.Intl;
    if (!LANGUAGES && !ZONE) {
      return;
    }
    const names = [
      "Collator", "DateTimeFormat", "NumberFormat", "PluralRules", "RelativeTimeFormat", "ListFormat", "DisplayNames",
      "Segmenter", "DurationFormat"
    ];
    for (let index = 0; index < names.length; index++) {
      const zoned = names[index] === "DateTimeFormat";
      if (!LANGUAGES && !zoned) {
        continue;
      }
      replaceConstructor(IntlOfRealm, names[index], nullObject({
        apply: function (target, thisArgument, args) {
          return apply(target, thisArgument, localizedArguments(args, 0, 1, zoned));
        },
        construct: function (target, args, newTarget) {
          return construct(target, localizedArguments(args, 0, 1, zoned), newTarget);
        }
      }));
    }

    function localize(object, key, localesIndex, optionsIndex, zoned) {
      replaceMethod(realm, object, key, function (original, args) {
        return apply(original, this, localizedArguments(args, localesIndex, optionsIndex, zoned));
      });
    }
    const datePrototype = win.Date.prototype;
    localize(datePrototype, "toLocaleString", 0, 1, true);
    localize(datePrototype, "toLocaleDateString", 0, 1, true);
    localize(datePrototype, "toLocaleTimeString", 0, 1, true);
    if (LANGUAGES) {
      localize(win.Number.prototype, "toLocaleString", 0, 1, false);
      localize(win.BigInt && win.BigInt.prototype, "toLocaleString", 0, 1, false);
      localize(win.String.prototype, "localeCompare", 1, 2, false);
      localize(win.String.prototype, "toLocaleUpperCase", 0, 1, false);
      localize(win.String.prototype, "toLocaleLowerCase", 0, 1, false);
    }
  }

  // MARK: - Time zone in Date

  const offsets = new MapConstructor();
  const scratch = new DateConstructor(0);
  const offsetFormatter = ZONE ? new DateTimeFormat("en-US", {
    timeZone: ZONE, hourCycle: "h23", era: "short", year: "numeric", month: "numeric", day: "numeric",
    hour: "numeric", minute: "numeric", second: "numeric"
  }) : null;
  const zoneNameFormatter = ZONE ? new DateTimeFormat(LANGUAGES || undefined, {
    timeZone: ZONE, timeZoneName: "long"
  }) : null;

  function scratchAt(time) {
    apply(dateSetTime, scratch, [time]);
    return scratch;
  }

  function utc(year, month, day, hour, minute, second) {
    apply(dateSetTime, scratch, [0]);
    apply(setUTCFullYear, scratch, [year, month, day]);
    apply(setUTCHours, scratch, [hour, minute, second, 0]);
    return apply(dateGetTime, scratch, []);
  }

  // Milliseconds to add to a time to get the profile's local time at that moment.
  function offsetAt(time) {
    const clamped = time > MAX_TIME ? MAX_TIME : time < -MAX_TIME ? -MAX_TIME : time;
    const key = floor(clamped / 60000);
    const cached = apply(mapGet, offsets, [key]);
    if (cached !== undefined) {
      return cached;
    }
    const parts = apply(formatToParts, offsetFormatter, [clamped]);
    let year = 0;
    let month = 1;
    let day = 1;
    let hour = 0;
    let minute = 0;
    let second = 0;
    let beforeCommonEra = false;
    for (let index = 0; index < parts.length; index++) {
      const part = parts[index];
      const value = +part.value;
      switch (part.type) {
      case "year": year = value; break;
      case "month": month = value; break;
      case "day": day = value; break;
      case "hour": hour = value; break;
      case "minute": minute = value; break;
      case "second": second = value; break;
      case "era": beforeCommonEra = part.value === "BC"; break;
      }
    }
    if (beforeCommonEra) {
      year = 1 - year;
    }
    const wholeSecond = clamped - (((clamped % 1000) + 1000) % 1000);
    const offset = utc(year, month - 1, day, hour, minute, second) - wholeSecond;
    if (apply(mapSize, offsets, []) > 4096) {
      apply(mapClear, offsets, []);
    }
    apply(mapSet, offsets, [key, offset]);
    return offset;
  }

  function timeClip(time) {
    return time === time && abs(time) <= MAX_TIME ? trunc(time) + 0 : NaN;
  }

  // The time whose local time in the profile's zone is `local`. As the language specifies, a local time that
  // happens twice is the earlier time, and one skipped by a transition is read with the offset before it.
  function fromLocal(local) {
    if (local !== local || abs(local) > MAX_TIME + 2 * DAY) {
      return NaN;
    }
    const before = offsetAt(local - DAY);
    const after = offsetAt(local + DAY);
    const early = local - before;
    const late = local - after;
    const earlyFits = offsetAt(early) === before;
    const lateFits = offsetAt(late) === after;
    if (earlyFits && lateFits) {
      return timeClip(early < late ? early : late);
    }
    if (lateFits) {
      return timeClip(late);
    }
    return timeClip(early);
  }

  function pad(value, width) {
    let text = "" + value;
    while (text.length < width) {
      text = "0" + text;
    }
    return text;
  }

  // The zone's standard and daylight names, by the offsets of the current year, for times Intl names by their
  // offset only, as before the zone's rules: Date's toString shows a name there.
  const zoneNames = ZONE ? (function () {
    const year = apply(getUTCFullYear, new DateConstructor(apply(dateNow, DateConstructor, [])), []);
    const january = apply(dateUTC, DateConstructor, [year, 0, 1]);
    const july = apply(dateUTC, DateConstructor, [year, 6, 1]);
    const januaryOffset = offsetAt(january);
    const julyOffset = offsetAt(july);
    const standardTime = januaryOffset <= julyOffset ? january : july;
    const daylightTime = januaryOffset <= julyOffset ? july : january;
    return {
      daylightOffset: januaryOffset === julyOffset ? null : offsetAt(daylightTime),
      standard: nameAt(standardTime),
      daylight: nameAt(daylightTime)
    };
  })() : null;

  function nameAt(time) {
    const parts = apply(formatToParts, zoneNameFormatter, [time]);
    let name = "";
    for (let index = 0; index < parts.length; index++) {
      if (parts[index].type === "timeZoneName") {
        name = parts[index].value;
      }
    }
    return name;
  }

  const timeNames = new MapConstructor();

  function zoneName(time, offset) {
    const key = floor(time / 60000);
    let name = apply(mapGet, timeNames, [key]);
    if (name === undefined) {
      name = nameAt(time);
      if (apply(regExpTest, OFFSET_NAME, [name]) && !apply(regExpTest, OFFSET_NAME, [zoneNames.standard])) {
        name = offset === zoneNames.daylightOffset ? zoneNames.daylight : zoneNames.standard;
      }
      if (apply(mapSize, timeNames, []) > 4096) {
        apply(mapClear, timeNames, []);
      }
      apply(mapSet, timeNames, [key, name]);
    }
    return name;
  }

  // Date's toString (both parts), toDateString (1) and toTimeString (2) in the profile's zone.
  function formatDate(time, which) {
    if (time !== time) {
      return "Invalid Date";
    }
    const offset = offsetAt(time);
    const local = scratchAt(time + offset);
    const year = apply(getUTCFullYear, local, []);
    const month = apply(getUTCMonth, local, []);
    const date = apply(getUTCDate, local, []);
    const day = apply(getUTCDay, local, []);
    const hours = apply(getUTCHours, local, []);
    const minutes = apply(getUTCMinutes, local, []);
    const seconds = apply(getUTCSeconds, local, []);
    let text = "";
    if (which & 1) {
      text = DAYS[day] + " " + MONTHS[month] + " " + pad(date, 2) + " " + (year < 0 ? "-" : "") + pad(abs(year), 4);
    }
    if (which & 2) {
      const offsetMinutes = abs(trunc(offset / 60000));
      const clock = pad(hours, 2) + ":" + pad(minutes, 2) + ":" + pad(seconds, 2) + " GMT" + (offset < 0 ? "-" : "+")
        + pad(floor(offsetMinutes / 60), 2) + pad(offsetMinutes % 60, 2) + " (" + zoneName(time, offset) + ")";
      text = text ? text + " " + clock : clock;
    }
    return text;
  }

  // Date.parse in the profile's zone: a text without a zone is a local time, except an ISO date without a time.
  function parseInZone(text) {
    const time = apply(dateParse, DateConstructor, [text]);
    if (time !== time || apply(regExpTest, ZONE_GIVEN, [text]) || apply(regExpTest, ISO_DATE_ONLY, [text])) {
      return time;
    }
    return fromLocal(localTimeOf(text, time));
  }

  // The local time a text without a zone names, as a time in UTC. The engine read it in the system's zone, which
  // moves a time inside that zone's own daylight saving gap: read the fields of an ISO text, and others as GMT.
  function localTimeOf(text, systemTime) {
    const fields = apply(regExpExec, ISO_LOCAL, [text]);
    if (fields) {
      const fraction = fields[7] ? +(fields[7] + "00").slice(0, 3) : 0;
      return utc(+fields[1], +fields[2] - 1, +fields[3], +fields[4], +fields[5], +(fields[6] || 0)) + fraction;
    }
    const systemLocal = systemTime - apply(dateGetTimezoneOffset, scratchAt(systemTime), []) * 60000;
    const asGMT = apply(dateParse, DateConstructor, [text + " GMT"]);
    return asGMT === asGMT && abs(asGMT - systemLocal) <= 3 * 3600000 ? asGMT : systemLocal;
  }

  function toNumbers(args) {
    const list = objectCreate(null);
    for (let index = 0; index < args.length; index++) {
      list[index] = +args[index];
    }
    list.length = args.length;
    return list;
  }

  function patchDate(realm) {
    if (!ZONE) {
      return;
    }
    const win = realm.win;
    const target = win.Date;
    const prototype = target.prototype;

    const getters = nullObject({
      getFullYear: getUTCFullYear, getMonth: getUTCMonth, getDate: getUTCDate, getDay: getUTCDay,
      getHours: getUTCHours, getMinutes: getUTCMinutes, getSeconds: getUTCSeconds,
      getMilliseconds: getUTCMilliseconds
    });
    for (const key in getters) {
      const utcGetter = getters[key];
      replaceMethod(realm, prototype, key, function () {
        const time = apply(dateGetTime, this, []);
        return time === time ? apply(utcGetter, scratchAt(time + offsetAt(time)), []) : NaN;
      });
    }
    replaceMethod(realm, prototype, "getYear", function () {
      const time = apply(dateGetTime, this, []);
      return time === time ? apply(getUTCFullYear, scratchAt(time + offsetAt(time)), []) - 1900 : NaN;
    });
    replaceMethod(realm, prototype, "getTimezoneOffset", function () {
      const time = apply(dateGetTime, this, []);
      if (time !== time) {
        return NaN;
      }
      const minutes = trunc(-offsetAt(time) / 60000);
      return minutes === 0 ? 0 : minutes;
    });

    const setters = nullObject({
      setFullYear: setUTCFullYear, setMonth: setUTCMonth, setDate: setUTCDate, setHours: setUTCHours,
      setMinutes: setUTCMinutes, setSeconds: setUTCSeconds, setMilliseconds: setUTCMilliseconds
    });
    for (const key in setters) {
      const utcSetter = setters[key];
      replaceMethod(realm, prototype, key, function (original, args) {
        const time = apply(dateGetTime, this, []);
        const numbers = toNumbers(args);
        const local = scratchAt(time === time ? time + offsetAt(time) : NaN);
        apply(utcSetter, local, numbers);
        const changed = apply(dateGetTime, local, []);
        return apply(dateSetTime, this, [fromLocal(changed)]);
      });
    }
    replaceMethod(realm, prototype, "setYear", function (original, args) {
      const time = apply(dateGetTime, this, []);
      const year = +args[0];
      if (year !== year) {
        return apply(dateSetTime, this, [NaN]);
      }
      const whole = trunc(year);
      const local = scratchAt(time === time ? time + offsetAt(time) : 0);
      apply(setUTCFullYear, local, [whole >= 0 && whole <= 99 ? 1900 + whole : year]);
      return apply(dateSetTime, this, [fromLocal(apply(dateGetTime, local, []))]);
    });

    replaceMethod(realm, prototype, "toString", function () {
      return formatDate(apply(dateGetTime, this, []), 3);
    });
    replaceMethod(realm, prototype, "toDateString", function () {
      return formatDate(apply(dateGetTime, this, []), 1);
    });
    replaceMethod(realm, prototype, "toTimeString", function () {
      return formatDate(apply(dateGetTime, this, []), 2);
    });
    replaceMethod(realm, target, "parse", function (original, args) {
      return parseInZone(`${args[0]}`);
    });
    replaceConstructor(win, "Date", nullObject({
      apply: function () {
        return formatDate(apply(dateNow, DateConstructor, []), 3);
      },
      construct: function (constructor, args, newTarget) {
        if (args.length === 1 && typeof args[0] === "string") {
          return construct(constructor, [parseInZone(args[0])], newTarget);
        }
        if (args.length < 2) {
          return construct(constructor, args, newTarget);
        }
        return construct(constructor, [fromLocal(apply(dateUTC, DateConstructor, args))], newTarget);
      }
    }));
  }

  function patchTemporal(realm) {
    const now = ZONE && realm.win.Temporal && realm.win.Temporal.Now;
    if (!now) {
      return;
    }
    replaceMethod(realm, now, "timeZoneId", function () {
      return ZONE;
    });
    const zoned = ["plainDateTimeISO", "plainDateISO", "plainTimeISO", "zonedDateTimeISO"];
    for (let index = 0; index < zoned.length; index++) {
      replaceMethod(realm, now, zoned[index], function (original, args) {
        const list = argumentList(args, 1);
        if (list[0] === undefined) {
          list[0] = ZONE;
        }
        return apply(original, this, list);
      });
    }
  }

  // MARK: - Noise

  // Whether the pixel at `index` of `data` differs from a neighbor inside the canvas. A pixel inside a plain area
  // gets no noise, so filling a shape and reading it back gives the color drawn.
  function isEdge(data, index, x, y, regionX, regionY, regionWidth, regionHeight, canvasWidth, canvasHeight) {
    const row = regionWidth * 4;
    const neighbors = [
      x > 0 && x - 1 >= regionX ? index - 4 : -1,
      x + 1 < canvasWidth && x + 1 < regionX + regionWidth ? index + 4 : -1,
      y > 0 && y - 1 >= regionY ? index - row : -1,
      y + 1 < canvasHeight && y + 1 < regionY + regionHeight ? index + row : -1
    ];
    for (let n = 0; n < 4; n++) {
      const other = neighbors[n];
      if (other >= 0 && (data[other] !== data[index] || data[other + 1] !== data[index + 1]
        || data[other + 2] !== data[index + 2] || data[other + 3] !== data[index + 3])) {
        return true;
      }
    }
    return false;
  }

  // Changes one color channel by one in about one in sixteen of the visible edge pixels of `output`, a region of
  // the canvas at (x, y). Which pixels and channels depends on the seed and the position in the canvas only, so a
  // region read on its own gets the same noise as in the whole canvas. `source` is the region with a pixel
  // more on each side, unchanged; it decides which pixels are edges.
  function addPixelNoise(salt, output, x, y, width, height, source, canvasWidth, canvasHeight) {
    const sourceWidth = width + 2;
    for (let row = 0; row < height; row++) {
      const pixelY = y + row;
      if (pixelY < 0 || pixelY >= canvasHeight) {
        continue;
      }
      for (let column = 0; column < width; column++) {
        const pixelX = x + column;
        if (pixelX < 0 || pixelX >= canvasWidth) {
          continue;
        }
        const hash = mix(mix(salt, pixelX), pixelY);
        if ((hash & 15) !== 0) {
          continue;
        }
        const sourceIndex = ((row + 1) * sourceWidth + column + 1) * 4;
        if (source[sourceIndex + 3] === 0
          || !isEdge(source, sourceIndex, pixelX, pixelY, x - 1, y - 1, sourceWidth, height + 2, canvasWidth,
            canvasHeight)) {
          continue;
        }
        const index = (row * width + column) * 4 + ((hash >>> 4) % 3);
        const step = (hash >>> 6) & 1 ? 1 : -1;
        const value = output[index] + step;
        output[index] = value < 0 || value > 255 ? output[index] - step : value;
      }
    }
  }

  // Changes about one in sixty-four samples of `data` by a millionth of their value: far below hearing, but enough
  // to change a sum of the samples. Silence, NaN and infinite values stay as they are.
  function addSampleNoise(salt, data) {
    const length = data.length;
    let index = salt & 63;
    while (index < length) {
      const sample = data[index];
      if (sample === sample && sample !== 0 && sample !== Infinity && sample !== -Infinity) {
        data[index] = sample + sample * (mix(salt, index) & 1 ? AUDIO_NOISE : -AUDIO_NOISE);
      }
      index += 1 + (mix(salt ^ 0x51ed, index) & 127);
    }
  }

  // Changes about one in sixty-four bytes of `data` by one, except those with the value of silence.
  function addByteNoise(salt, data, silence) {
    const length = data.length;
    let index = salt & 63;
    while (index < length) {
      const value = data[index];
      if (value !== silence) {
        const step = mix(salt, index) & 1 ? 1 : -1;
        const changed = value + step;
        data[index] = changed < 0 || changed > 255 ? value - step : changed;
      }
      index += 1 + (mix(salt ^ 0x51ed, index) & 127);
    }
  }

  // MARK: - Canvas

  function patchCanvas(realm) {
    const win = realm.win;
    const Canvas = win.HTMLCanvasElement;
    const Offscreen = win.OffscreenCanvas;
    const Context2D = win.CanvasRenderingContext2D;
    const OffscreenContext2D = win.OffscreenCanvasRenderingContext2D;
    if (!Canvas || !Context2D) {
      return;
    }
    const canvasWidth = getOwnPropertyDescriptor(Canvas.prototype, "width");
    const canvasHeight = getOwnPropertyDescriptor(Canvas.prototype, "height");
    const offscreenWidth = Offscreen && getOwnPropertyDescriptor(Offscreen.prototype, "width");
    const offscreenHeight = Offscreen && getOwnPropertyDescriptor(Offscreen.prototype, "height");
    const canvasGetContext = Canvas.prototype.getContext;
    const offscreenGetContext = Offscreen && Offscreen.prototype.getContext;
    const contextCanvas = getOwnPropertyDescriptor(Context2D.prototype, "canvas").get;
    const offscreenContextCanvas = OffscreenContext2D
      && getOwnPropertyDescriptor(OffscreenContext2D.prototype, "canvas").get;
    const drawImage = Context2D.prototype.drawImage;
    const getImageData = Context2D.prototype.getImageData;
    const putImageData = Context2D.prototype.putImageData;
    const imageDataData = getOwnPropertyDescriptor(win.ImageData.prototype, "data").get;
    const ownerDocument = getOwnPropertyDescriptor(win.Node.prototype, "ownerDocument").get;
    const createElement = win.Document.prototype.createElement;

    function remember(original, args) {
      const context = apply(original, this, args);
      if (context) {
        apply(weakMapSet, contexts, [this, context]);
      }
      return context;
    }
    replaceMethod(realm, Canvas.prototype, "getContext", remember);
    if (Offscreen) {
      replaceMethod(realm, Offscreen.prototype, "getContext", remember);
    }

    function colorSpaceOf(context) {
      try {
        const space = context.drawingBufferColorSpace
          || (context.getContextAttributes && context.getContextAttributes().colorSpace);
        return space === "display-p3" ? space : "srgb";
      } catch (e) {
        return "srgb";
      }
    }

    // A copy of the canvas with noise, or null for a canvas the page never drew in, an empty or a tainted one.
    function noisyCopy(canvas, isOffscreen) {
      const context = apply(weakMapGet, contexts, [canvas]);
      if (!context) {
        return null;
      }
      const width = apply((isOffscreen ? offscreenWidth : canvasWidth).get, canvas, []);
      const height = apply((isOffscreen ? offscreenHeight : canvasHeight).get, canvas, []);
      if (!width || !height) {
        return null;
      }
      let copy;
      if (isOffscreen) {
        copy = new Offscreen(width, height);
      } else {
        copy = apply(createElement, apply(ownerDocument, canvas, []), ["canvas"]);
        apply(canvasWidth.set, copy, [width]);
        apply(canvasHeight.set, copy, [height]);
      }
      const options = nullObject({ colorSpace: colorSpaceOf(context), willReadFrequently: true });
      const copyContext = apply(isOffscreen ? offscreenGetContext : canvasGetContext, copy, ["2d", options]);
      apply(isOffscreen ? OffscreenContext2D.prototype.drawImage : drawImage, copyContext, [canvas, 0, 0]);
      const read = isOffscreen ? OffscreenContext2D.prototype.getImageData : getImageData;
      let image;
      let source;
      try {
        image = apply(read, copyContext, [0, 0, width, height]);
        source = apply(read, copyContext, [-1, -1, width + 2, height + 2]);
      } catch (e) {
        return null;
      }
      addPixelNoise(CANVAS_SALT, apply(imageDataData, image, []), 0, 0, width, height, apply(imageDataData, source, []),
        width, height);
      apply(isOffscreen ? OffscreenContext2D.prototype.putImageData : putImageData, copyContext, [image, 0, 0]);
      return copy;
    }

    function exportsCopy(isOffscreen) {
      return function (original, args) {
        let copy = null;
        try {
          copy = noisyCopy(this, isOffscreen);
        } catch (e) {
          copy = null;
        }
        return apply(original, copy || this, args);
      };
    }
    replaceMethod(realm, Canvas.prototype, "toDataURL", exportsCopy(false));
    replaceMethod(realm, Canvas.prototype, "toBlob", exportsCopy(false));
    if (Offscreen) {
      replaceMethod(realm, Offscreen.prototype, "convertToBlob", exportsCopy(true));
    }

    function readsWithNoise(canvasOf, isOffscreen) {
      return function (original, args) {
        const numbers = argumentList(args, 0);
        for (let index = 0; index < 4 && index < numbers.length; index++) {
          numbers[index] = +numbers[index] | 0;
        }
        const image = apply(original, this, numbers);
        try {
          const canvas = apply(canvasOf, this, []);
          const canvasW = apply((isOffscreen ? offscreenWidth : canvasWidth).get, canvas, []);
          const canvasH = apply((isOffscreen ? offscreenHeight : canvasHeight).get, canvas, []);
          let x = numbers[0];
          let y = numbers[1];
          const width = image.width;
          const height = image.height;
          if (numbers[2] < 0) {
            x += numbers[2];
          }
          if (numbers[3] < 0) {
            y += numbers[3];
          }
          const around = argumentList(numbers, 5);
          around[0] = x - 1;
          around[1] = y - 1;
          around[2] = width + 2;
          around[3] = height + 2;
          const source = apply(original, this, around);
          addPixelNoise(CANVAS_SALT, apply(imageDataData, image, []), x, y, width, height,
            apply(imageDataData, source, []), canvasW, canvasH);
        } catch (e) {
          // The page gets the data without noise rather than an error it would not get otherwise.
        }
        return image;
      };
    }
    replaceMethod(realm, Context2D.prototype, "getImageData", readsWithNoise(contextCanvas, false));
    if (OffscreenContext2D && Offscreen) {
      replaceMethod(realm, OffscreenContext2D.prototype, "getImageData", readsWithNoise(offscreenContextCanvas, true));
    }
  }

  // MARK: - WebGL

  function patchWebGL(realm) {
    const win = realm.win;
    const prototypes = [win.WebGLRenderingContext, win.WebGL2RenderingContext];
    for (let index = 0; index < prototypes.length; index++) {
      const prototype = prototypes[index] && prototypes[index].prototype;
      if (!prototype) {
        continue;
      }
      const getParameter = prototype.getParameter;
      if (WEBGL_VENDOR !== null || WEBGL_RENDERER !== null) {
        replaceMethod(realm, prototype, "getParameter", function (original, args) {
          const value = apply(original, this, args);
          if (value !== null && args[0] === 0x9245 && WEBGL_VENDOR !== null) {
            return WEBGL_VENDOR;
          }
          if (value !== null && args[0] === 0x9246 && WEBGL_RENDERER !== null) {
            return WEBGL_RENDERER;
          }
          return value;
        });
      }
      const isWebGL2 = index === 1;
      replaceMethod(realm, prototype, "readPixels", function (original, args) {
        const result = apply(original, this, args);
        try {
          addReadPixelsNoise(this, getParameter, isWebGL2, args);
        } catch (e) {
          // As for the canvas.
        }
        return result;
      });
    }
  }

  function addReadPixelsNoise(context, getParameter, isWebGL2, args) {
    const pixels = args[6];
    if (args[4] !== 0x1908 || args[5] !== 0x1401 || !pixels || typeof pixels !== "object") {
      return;
    }
    const tag = apply(typedArrayTag, pixels, []);
    if (tag !== "Uint8Array" && tag !== "Uint8ClampedArray") {
      return;
    }
    if (isWebGL2 && (apply(getParameter, context, [0x0d02]) || apply(getParameter, context, [0x0d03])
      || apply(getParameter, context, [0x0d04]))) {
      return;
    }
    const x = args[0] | 0;
    const y = args[1] | 0;
    const width = args[2] | 0;
    const height = args[3] | 0;
    const alignment = apply(getParameter, context, [0x0d05]) || 4;
    const stride = Math.ceil(width * 4 / alignment) * alignment;
    const start = isWebGL2 && args.length > 7 ? args[7] >>> 0 : 0;
    if (width <= 0 || height <= 0 || start + stride * (height - 1) + width * 4 > pixels.length) {
      return;
    }
    // The region goes into a packed copy for the noise, and into a copy with its outer pixels repeated around it,
    // so that only pixels inside the region make a pixel an edge.
    const rowLength = width * 4;
    const sourceRow = (width + 2) * 4;
    const packed = new Uint8Array(rowLength * height);
    const source = new Uint8Array(sourceRow * (height + 2));
    for (let row = -1; row <= height; row++) {
      const fromRow = row < 0 ? 0 : row >= height ? height - 1 : row;
      for (let column = -1; column <= width; column++) {
        const fromColumn = column < 0 ? 0 : column >= width ? width - 1 : column;
        const inside = row === fromRow && column === fromColumn;
        for (let channel = 0; channel < 4; channel++) {
          const value = pixels[start + fromRow * stride + fromColumn * 4 + channel];
          source[(row + 1) * sourceRow + (column + 1) * 4 + channel] = value;
          if (inside) {
            packed[row * rowLength + column * 4 + channel] = value;
          }
        }
      }
    }
    addPixelNoise(WEBGL_SALT, packed, x, y, width, height, source, x + width + 1, y + height + 1);
    for (let row = 0; row < height; row++) {
      for (let column = 0; column < rowLength; column++) {
        pixels[start + row * stride + column] = packed[row * rowLength + column];
      }
    }
  }

  // MARK: - Audio

  function patchAudio(realm) {
    const win = realm.win;
    const AudioBufferOfRealm = win.AudioBuffer;
    if (AudioBufferOfRealm) {
      const noisedChannels = new WeakMapConstructor();
      const prototype = AudioBufferOfRealm.prototype;
      const getChannelData = prototype.getChannelData;
      const noiseOnce = function (buffer, channel, data) {
        let channels = apply(weakMapGet, noisedChannels, [buffer]);
        if (!channels) {
          channels = objectCreate(null);
          apply(weakMapSet, noisedChannels, [buffer, channels]);
        }
        if (!channels[channel]) {
          channels[channel] = true;
          addSampleNoise(mix(AUDIO_SALT, channel), data);
        }
      };
      replaceMethod(realm, prototype, "getChannelData", function (original, args) {
        const numbers = toNumbers(args);
        const data = apply(original, this, numbers);
        noiseOnce(this, numbers[0] >>> 0, data);
        return data;
      });
      replaceMethod(realm, prototype, "copyFromChannel", function (original, args) {
        const list = argumentList(args, 0);
        if (list.length > 1) {
          list[1] = +list[1];
          try {
            noiseOnce(this, list[1] >>> 0, apply(getChannelData, this, [list[1]]));
          } catch (e) {
            // The original reports a wrong channel.
          }
        }
        return apply(original, this, list);
      });
    }
    const analyser = win.AnalyserNode && win.AnalyserNode.prototype;
    const floats = ["getFloatFrequencyData", "getFloatTimeDomainData"];
    for (let index = 0; index < floats.length; index++) {
      const salt = mix(AUDIO_SALT, 0x100 + index);
      replaceMethod(realm, analyser, floats[index], function (original, args) {
        const result = apply(original, this, args);
        addSampleNoise(salt, args[0]);
        return result;
      });
    }
    replaceMethod(realm, analyser, "getByteFrequencyData", function (original, args) {
      const result = apply(original, this, args);
      addByteNoise(mix(AUDIO_SALT, 0x102), args[0], 0);
      return result;
    });
    replaceMethod(realm, analyser, "getByteTimeDomainData", function (original, args) {
      const result = apply(original, this, args);
      addByteNoise(mix(AUDIO_SALT, 0x103), args[0], 128);
      return result;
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
