// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation
import Network

/// The proxy each profile's requests outside the web views go through. The app sets a profile's configurations
/// before any of its requests can start, and again whenever its proxy changes. A profile it has not set gets a
/// proxy that cannot be reached, so its requests fail instead of connecting directly.
@available(iOS 17.0, *)
public final class TotusProxyRoutes: @unchecked Sendable {
    public static let shared = TotusProxyRoutes()

    /// The ID of the default profile, which tabs store as nil.
    public static let defaultProfileID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private let lock = NSLock()
    private var routes: [UUID: [ProxyConfiguration]] = [:]
    private var revisions: [UUID: UInt64] = [:]
    private var nextRevision: UInt64 = 1
    private var activeID = TotusProxyRoutes.defaultProfileID
    private var windowProfileIDs: [WindowUUID: UUID] = [:]

    public init() {}

    /// Sets the configurations for a profile; nil is the default profile. An empty list connects directly.
    /// Sessions configured for the profile before this are out of date from now on.
    public func setConfigurations(_ configurations: [ProxyConfiguration], forProfile id: UUID?) {
        lock.withLock {
            let key = id ?? Self.defaultProfileID
            routes[key] = configurations
            bumpRevision(of: key)
        }
    }

    public func removeProfile(_ id: UUID) {
        lock.withLock {
            routes.removeValue(forKey: id)
            bumpRevision(of: id)
        }
    }

    public func configurations(forProfile id: UUID?) -> [ProxyConfiguration] {
        lock.withLock { routes[id ?? Self.defaultProfileID] } ?? [Self.unreachable]
    }

    /// The profile of the tab in front, for requests not made for a particular tab (search suggestions, icons).
    public var activeProfileID: UUID? {
        get { lock.withLock { activeID == Self.defaultProfileID ? nil : activeID } }
        set { lock.withLock { activeID = newValue ?? Self.defaultProfileID } }
    }

    public var activeConfigurations: [ProxyConfiguration] {
        configurations(forProfile: activeProfileID)
    }

    /// Records the profile in use in a window (that of the tab last selected there), which also becomes the
    /// active profile.
    public func setProfileID(_ id: UUID?, inWindow window: WindowUUID) {
        lock.withLock {
            windowProfileIDs[window] = id ?? Self.defaultProfileID
            activeID = id ?? Self.defaultProfileID
        }
    }

    /// The profile of a window that has selected a tab becomes the active profile.
    public func activateWindow(_ window: WindowUUID) {
        lock.withLock {
            if let id = windowProfileIDs[window] { activeID = id }
        }
    }

    public func removeWindow(_ window: WindowUUID) {
        _ = lock.withLock { windowProfileIDs.removeValue(forKey: window) }
    }

    /// The profile whose requests and data the UI of `window` uses. Without a window, that of
    /// `TotusWindowContext.window`; without either, or for a window where no tab has been selected yet, the
    /// active profile.
    public func profileID(inWindow window: WindowUUID?) -> UUID? {
        let window = window ?? TotusWindowContext.window
        return lock.withLock {
            let id = window.flatMap { windowProfileIDs[$0] } ?? activeID
            return id == Self.defaultProfileID ? nil : id
        }
    }

    /// Prepares `configuration` for requests made for a profile (nil is the default profile): its proxy, and
    /// cookie, cache and credential stores that no other session shares. The returned route must go with every
    /// request of a session made from `configuration`; `TotusNetwork` sends none once the proxy has changed.
    public func configure(_ configuration: URLSessionConfiguration, forProfile id: UUID?) -> TotusRoute {
        let key = id ?? Self.defaultProfileID
        let (configurations, revision) = lock.withLock {
            (routes[key] ?? [Self.unreachable], revisions[key] ?? 0)
        }
        let isolated = URLSessionConfiguration.ephemeral
        configuration.proxyConfigurations = configurations
        configuration.httpCookieStorage = isolated.httpCookieStorage
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return TotusRoute(profileID: id == Self.defaultProfileID ? nil : id, revision: revision, routes: self)
    }

    /// `configure(_:forProfile:)` for the profile in front.
    /// `configure(_:forProfile:)` for the profile of `TotusWindowContext.window`, or else the active profile.
    public func configureForActiveProfile(_ configuration: URLSessionConfiguration) -> TotusRoute {
        configure(configuration, forProfile: profileID(inWindow: nil))
    }

    func isCurrent(_ route: TotusRoute) -> Bool {
        let key = route.profileID ?? Self.defaultProfileID
        return lock.withLock { (revisions[key] ?? 0) == route.revision }
    }

    /// An HTTP CONNECT proxy on loopback's discard port, which nothing serves. Failover is off, so connections
    /// fail without leaving the device.
    public static var unreachable: ProxyConfiguration {
        var configuration = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: .ipv6(.loopback), port: 9))
        configuration.allowFailover = false
        return configuration
    }

    private func bumpRevision(of key: UUID) {
        revisions[key] = nextRevision
        nextRevision += 1
    }
}

/// The profile and proxy a session was configured for, by `TotusProxyRoutes.configure(_:forProfile:)`.
@available(iOS 17.0, *)
public struct TotusRoute: Sendable {
    /// nil is the default profile.
    public let profileID: UUID?
    let revision: UInt64
    let routes: TotusProxyRoutes

    /// False once the profile's proxy has changed: the session must be replaced before it sends anything.
    public var isCurrent: Bool { routes.isCurrent(self) }
}

/// The window whose action is being handled, for code that is not handed it: what it reads of the profile in
/// use (`TotusProxyRoutes.profileID(inWindow: nil)`) is that window's. Bound with `$window.withValue`.
public enum TotusWindowContext {
    @TaskLocal public static var window: WindowUUID?
}

/// Keeps a session for each profile, and replaces it when the profile's proxy changes.
@available(iOS 17.0, *)
public final class TotusSessionSlot: @unchecked Sendable {
    private let lock = NSLock()
    private let routes: TotusProxyRoutes
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration
    private let makeSession: @Sendable (URLSessionConfiguration) -> URLSession
    private var sessions: [UUID: (session: URLSession, route: TotusRoute)] = [:]

    /// - Parameters:
    ///   - makeConfiguration: a new configuration for each session.
    ///   - makeSession: the session for a configuration the slot has prepared.
    public init(
        routes: TotusProxyRoutes = .shared,
        makeConfiguration: @escaping @Sendable () -> URLSessionConfiguration,
        makeSession: @escaping @Sendable (URLSessionConfiguration) -> URLSession = { URLSession(configuration: $0) }
    ) {
        self.routes = routes
        self.makeConfiguration = makeConfiguration
        self.makeSession = makeSession
    }

    /// The session for the profile of `TotusWindowContext.window`, or else the active profile, and its route.
    public func session() -> (session: URLSession, route: TotusRoute) {
        session(forWindow: nil)
    }

    /// The session for the profile a window uses (`TotusProxyRoutes.profileID(inWindow:)`), and its route.
    public func session(forWindow window: WindowUUID?) -> (session: URLSession, route: TotusRoute) {
        session(forProfile: routes.profileID(inWindow: window))
    }

    /// The session for a profile (nil is the default profile), and its route.
    public func session(forProfile profileID: UUID?) -> (session: URLSession, route: TotusRoute) {
        let key = profileID ?? TotusProxyRoutes.defaultProfileID
        let (result, replaced) = lock.withLock { () -> ((URLSession, TotusRoute), URLSession?) in
            if let current = sessions[key], current.route.isCurrent {
                return ((current.session, current.route), nil)
            }
            let configuration = makeConfiguration()
            let route = routes.configure(configuration, forProfile: profileID)
            let session = makeSession(configuration)
            let replaced = sessions[key]?.session
            sessions[key] = (session, route)
            return ((session, route), replaced)
        }
        replaced?.finishTasksAndInvalidate()
        return result
    }

    public func invalidate() {
        let all = lock.withLock {
            defer { sessions.removeAll() }
            return sessions.values.map(\.session)
        }
        all.forEach { $0.invalidateAndCancel() }
    }
}
#endif
