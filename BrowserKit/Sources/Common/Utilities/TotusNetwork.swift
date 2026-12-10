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
}

public enum TotusNetworkError: Error, Equatable {
    /// WebKit's User-Agent could not be read, or this process never set an identity (an app extension).
    case userAgentUnavailable
    /// The profile's proxy changed after the session was configured; it must be replaced before it sends.
    case proxyChanged
}

/// Every request Totus makes outside its web views takes its User-Agent from here, at the time it is sent.
/// None leaves with a User-Agent Totus composed itself or with CFNetwork's default.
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

    public func mobileUserAgent() async throws -> String {
        guard let identity = lock.withLock({ self.identity }) else {
            throw TotusNetworkError.userAgentUnavailable
        }
        return try await identity.mobileUserAgent()
    }

    /// The User-Agent for a request of a session configured for `route`. Throws when the session's proxy is out
    /// of date or there is no User-Agent; then the request must not be sent.
    @available(iOS 17.0, *)
    public func userAgent(for route: TotusRoute) async throws -> String {
        let userAgent = try await mobileUserAgent()
        guard route.isCurrent else { throw TotusNetworkError.proxyChanged }
        return userAgent
    }

    /// `request` with the web views' User-Agent, for a session configured for `route`.
    @available(iOS 17.0, *)
    public func prepare(_ request: URLRequest, route: TotusRoute) async throws -> URLRequest {
        var request = request
        request.setValue(try await userAgent(for: route), forHTTPHeaderField: "User-Agent")
        return request
    }
}

public extension URLSession {
    /// Starts a data task for `request` once `network` has the web views' User-Agent, which it sends. If there
    /// is none, or this session's proxy is out of date, nothing is sent and `completionHandler` gets the error.
    @available(iOS 17.0, *)
    func totusDataTask(
        with request: URLRequest,
        route: TotusRoute,
        network: TotusNetwork = .shared,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void
    ) {
        Task {
            do {
                let request = try await network.prepare(request, route: route)
                dataTask(with: request, completionHandler: completionHandler).resume()
            } catch {
                completionHandler(nil, nil, error)
            }
        }
    }
}
#endif
