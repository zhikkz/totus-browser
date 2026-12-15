// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit

/// WebKit process pools whose pages read another time zone than the system's. WebKit sets a pool's time zone in
/// each web content process it starts, so `Date` and `Intl` give it in every page, frame and worker alike. There is
/// no public API for it: the pool's configuration is private, and a WebKit without it gives no pool. Pools are
/// `WKProcessPool` objects, typed `NSObject` here because the class is deprecated as a way to share or separate
/// website data, which it no longer does.
@MainActor
final class TotusTimeZonePools {
    static let shared = TotusTimeZonePools()

    private static let poolClass = "WKProcessPool"
    private static let configurationClass = "_WKProcessPoolConfiguration"
    private static let timeZoneKey = "timeZoneOverride"
    private static let timeZoneSetter = "setTimeZoneOverride:"
    private static let configurationKey = "_configuration"
    private static let makePoolSelector = "_processPoolWithConfiguration:"
    private static let poolKey = "processPool"

    private var pools: [String: NSObject] = [:]
    private let poolMaker: @MainActor (String) -> NSObject?

    init(makePool: @escaping @MainActor (String) -> NSObject? = { TotusTimeZonePools.makePool(timeZone: $0) }) {
        poolMaker = makePool
    }

    /// The pool for `timeZone`, an IANA identifier; nil if WebKit has no way to give one.
    func pool(forTimeZone timeZone: String) -> NSObject? {
        if let pool = pools[timeZone] { return pool }
        guard TimeZone(identifier: timeZone) != nil, let pool = poolMaker(timeZone) else { return nil }
        pools[timeZone] = pool
        return pool
    }

    /// Makes the configuration's web views use the pool for `timeZone`. False if WebKit has no way to.
    @discardableResult
    func apply(timeZone: String, to configuration: WKWebViewConfiguration) -> Bool {
        guard configuration.responds(to: NSSelectorFromString(Self.poolKey)),
              let pool = pool(forTimeZone: timeZone) else { return false }
        configuration.setValue(pool, forKey: Self.poolKey)
        return Self.timeZone(of: configuration) == timeZone
    }

    /// The time zone the pages of web views made from `configuration` read; nil for the system's, or when WebKit
    /// cannot tell.
    static func timeZone(of configuration: WKWebViewConfiguration) -> String? {
        guard configuration.responds(to: NSSelectorFromString(poolKey)),
              let pool = configuration.value(forKey: poolKey) as? NSObject else { return nil }
        return timeZone(ofPool: pool)
    }

    static func timeZone(ofPool pool: NSObject) -> String? {
        guard pool.responds(to: NSSelectorFromString(configurationKey)),
              let configuration = pool.value(forKey: configurationKey) as? NSObject,
              configuration.responds(to: NSSelectorFromString(timeZoneKey)),
              let timeZone = configuration.value(forKey: timeZoneKey) as? String,
              !timeZone.isEmpty else { return nil }
        return timeZone
    }

    /// Whether this WebKit can give a pool a time zone.
    static var isSupported: Bool {
        guard let poolType = NSClassFromString(poolClass),
              let configurationType = NSClassFromString(configurationClass) else { return false }
        return class_getClassMethod(poolType, NSSelectorFromString(makePoolSelector)) != nil
            && class_respondsToSelector(configurationType, NSSelectorFromString(timeZoneSetter))
            && class_respondsToSelector(poolType, NSSelectorFromString(configurationKey))
            && class_respondsToSelector(WKWebViewConfiguration.self, NSSelectorFromString(poolKey))
    }

    private typealias MakePool = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?

    static func makePool(timeZone: String) -> NSObject? {
        let selector = NSSelectorFromString(makePoolSelector)
        guard isSupported,
              let poolType = NSClassFromString(poolClass),
              let configurationType = NSClassFromString(configurationClass) as? NSObject.Type,
              let method = class_getClassMethod(poolType, selector) else { return nil }
        let configuration = configurationType.init()
        configuration.setValue(timeZone, forKey: timeZoneKey)
        let make = unsafeBitCast(method_getImplementation(method), to: MakePool.self)
        guard let pool = make(poolType as AnyObject, selector, configuration)?.takeUnretainedValue() as? NSObject,
              Self.timeZone(ofPool: pool) == timeZone else { return nil }
        return pool
    }
}
