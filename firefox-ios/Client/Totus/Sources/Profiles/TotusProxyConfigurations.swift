// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Network

/// How a profile's connections leave the device.
enum TotusProxyRoute: Equatable, Sendable {
    case direct
    case proxy(TotusProxySettings)
    /// The profile has a proxy, but it cannot be used (its settings are invalid, or its password cannot be read).
    /// Nothing may connect, directly or otherwise.
    case blocked
}

/// Builds the `ProxyConfiguration`s a profile's web views and URL sessions use.
enum TotusProxyConfigurations {
    static func route(for profile: TotusProfile, credentials: TotusProxyCredentialStoring) -> TotusProxyRoute {
        let credential = profile.proxy?.hasCredential == true ? try? credentials.credential(for: profile.id) : nil
        return route(for: profile, credential: credential)
    }

    static func route(for profile: TotusProfile, credential: TotusProxyCredential?) -> TotusProxyRoute {
        guard let proxy = profile.proxy else { return .direct }
        guard proxy.isValid else { return .blocked }
        if proxy.hasCredential && credential == nil { return .blocked }
        return .proxy(proxy)
    }

    /// The configurations for a route. Every one has `allowFailover` off, so when the proxy fails nothing falls
    /// back to a direct connection. An empty list connects directly.
    static func configurations(for route: TotusProxyRoute,
                               credential: TotusProxyCredential?) -> [ProxyConfiguration] {
        switch route {
        case .direct:
            return []
        case .blocked:
            return [TotusProxyRoutes.unreachable]
        case .proxy(let settings):
            guard let port = NWEndpoint.Port(rawValue: settings.port) else { return [TotusProxyRoutes.unreachable] }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(settings.normalizedHost), port: port)
            var configuration: ProxyConfiguration
            switch settings.kind {
            case .http:
                configuration = ProxyConfiguration(httpCONNECTProxy: endpoint)
            case .https:
                configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: NWProtocolTLS.Options())
            case .socks5:
                configuration = ProxyConfiguration(socksv5Proxy: endpoint)
            }
            if settings.hasCredential {
                guard let credential else { return [TotusProxyRoutes.unreachable] }
                configuration.applyCredential(username: credential.username, password: credential.password)
            }
            configuration.allowFailover = false
            return [configuration]
        }
    }

    /// The configurations for a profile, reading its password from `credentials`.
    static func configurations(for profile: TotusProfile,
                               credentials: TotusProxyCredentialStoring) -> [ProxyConfiguration] {
        let credential = profile.proxy?.hasCredential == true ? try? credentials.credential(for: profile.id) : nil
        return configurations(for: route(for: profile, credential: credential), credential: credential)
    }
}
