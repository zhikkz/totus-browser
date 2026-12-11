// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation

/// Supplies what Totus's requests outside its web views send, so that they match the web views.
public protocol TotusRequestIdentity: Sendable {
    /// The mobile User-Agent WebKit generated on this system. Waits while the app reads it; throws when it
    /// cannot be read, and then the request must not be sent.
    func mobileUserAgent() async throws -> String

    /// What a request made for no tab sends: Safari's User-Agent in the mode a new tab starts in (desktop on
    /// iPad, mobile on iPhone). Throws like `mobileUserAgent()`.
    func standardUserAgent() async throws -> String
}

/// Whose User-Agent a request sends.
public enum TotusRequestUserAgent: Sendable, Equatable {
    /// A request made for no tab (search suggestions, icons): `TotusRequestIdentity.standardUserAgent()`.
    case standard
    /// A request made for a tab sends exactly what the tab's web view sends: its `customUserAgent`, or WebKit's
    /// mobile User-Agent when it has none.
    case tab(customUserAgent: String?)
}

public enum TotusNetworkError: Error, Equatable {
    /// WebKit's User-Agent could not be read, or this process never set an identity (an app extension).
    case userAgentUnavailable
    /// The profile's proxy changed after the session was configured; it must be replaced before it sends.
    case proxyChanged
}

/// Every request Totus makes outside its web views takes its User-Agent from here, at the time it is sent: one the
/// web views send too. None leaves with CFNetwork's default or with a mobile User-Agent WebKit did not generate.
public final class TotusNetwork: @unchecked Sendable {
    public static let shared = TotusNetwork()

    private let lock = NSLock()
    private var identity: TotusRequestIdentity?

    public init(identity: TotusRequestIdentity? = nil) {
        self.identity = identity
    }

    /// Set at launch by the app.
    public func setIdentity(_ identity: TotusRequestIdentity?) {
        lock.withLock { self.identity = identity }
    }

    public func userAgent(_ userAgent: TotusRequestUserAgent = .standard) async throws -> String {
        if case .tab(let customUserAgent?) = userAgent, !customUserAgent.isEmpty {
            return customUserAgent
        }
        guard let identity = lock.withLock({ self.identity }) else {
            throw TotusNetworkError.userAgentUnavailable
        }
        switch userAgent {
        case .standard: return try await identity.standardUserAgent()
        case .tab: return try await identity.mobileUserAgent()
        }
    }

    /// The User-Agent for a request of a session configured for `route`. Throws when the session's proxy is out
    /// of date or there is no User-Agent; then the request must not be sent.
    @available(iOS 17.0, *)
    public func userAgent(for route: TotusRoute, _ userAgent: TotusRequestUserAgent = .standard) async throws -> String {
        let value = try await self.userAgent(userAgent)
        guard route.isCurrent else { throw TotusNetworkError.proxyChanged }
        return value
    }

    /// `request` with the User-Agent of `userAgent`, for a session configured for `route`.
    @available(iOS 17.0, *)
    public func prepare(
        _ request: URLRequest,
        route: TotusRoute,
        userAgent: TotusRequestUserAgent = .standard
    ) async throws -> URLRequest {
        var request = request
        request.setValue(try await self.userAgent(for: route, userAgent), forHTTPHeaderField: "User-Agent")
        return request
    }
}

public extension URLSession {
    /// Starts a data task for `request` once `network` has the User-Agent of `userAgent`, which it sends. If there
    /// is none, or this session's proxy is out of date, nothing is sent and `completionHandler` gets the error.
    @available(iOS 17.0, *)
    func totusDataTask(
        with request: URLRequest,
        route: TotusRoute,
        userAgent: TotusRequestUserAgent = .standard,
        network: TotusNetwork = .shared,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void
    ) {
        Task {
            do {
                let request = try await network.prepare(request, route: route, userAgent: userAgent)
                dataTask(with: request, completionHandler: completionHandler).resume()
            } catch {
                completionHandler(nil, nil, error)
            }
        }
    }
}
#endif
