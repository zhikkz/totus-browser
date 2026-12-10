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
    private var activeID = TotusProxyRoutes.defaultProfileID

    public init() {}

    /// Sets the configurations for a profile; nil is the default profile. An empty list connects directly.
    public func setConfigurations(_ configurations: [ProxyConfiguration], forProfile id: UUID?) {
        lock.withLock { routes[id ?? Self.defaultProfileID] = configurations }
    }

    public func removeProfile(_ id: UUID) {
        lock.withLock { _ = routes.removeValue(forKey: id) }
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

    /// An HTTP CONNECT proxy on loopback's discard port, which nothing serves. Failover is off, so connections
    /// fail without leaving the device.
    public static var unreachable: ProxyConfiguration {
        var configuration = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: .ipv6(.loopback), port: 9))
        configuration.allowFailover = false
        return configuration
    }
}

public extension URLSessionConfiguration {
    /// Routes this session through the proxy of `profileID`'s profile (nil is the default profile).
    @available(iOS 17.0, *)
    func totusProxy(profile profileID: UUID?, routes: TotusProxyRoutes = .shared) -> URLSessionConfiguration {
        proxyConfigurations = routes.configurations(forProfile: profileID)
        return self
    }

    /// Routes this session through the proxy of the profile in front.
    @available(iOS 17.0, *)
    func totusActiveProxy(routes: TotusProxyRoutes = .shared) -> URLSessionConfiguration {
        proxyConfigurations = routes.activeConfigurations
        return self
    }
}
#endif
