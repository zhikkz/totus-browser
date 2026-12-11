// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import WebKit

/// The mobile User-Agent WebKit generates for Totus's web views, for requests made outside them. It is read once
/// per system from an off-screen web view and kept in `TotusUserAgentCache`; until then requests wait for it, so
/// none goes out with a User-Agent Totus composed itself.
actor TotusUserAgentIdentity: TotusRequestIdentity {
    /// Hands the User-Agent of a web view configured like Totus's tabs, or nil if WebKit did not answer.
    typealias Reader = @Sendable () async -> String?

    private let cache: TotusUserAgentCache
    private let device: String
    private let attempts: Int
    private let read: Reader
    private let standardDesktopUserAgent: String?
    private var reading: Task<String?, Never>?

    /// - Parameters:
    ///   - device: `UIDevice.current.model`; a cached User-Agent read on another kind of device is read again.
    ///   - standardDesktopUserAgent: what requests made for no tab send where new tabs start with the desktop
    ///     site (iPad); nil where they start with the mobile site, and then those requests send the mobile one.
    ///   - attempts: how many times WebKit is asked before requests fail.
    init(cache: TotusUserAgentCache = TotusUserAgentCache(),
         device: String,
         standardDesktopUserAgent: String? = nil,
         attempts: Int = 3,
         read: @escaping Reader = { await TotusUserAgentLearner.read(timeout: 60) }) {
        self.cache = cache
        self.device = device
        self.standardDesktopUserAgent = standardDesktopUserAgent
        self.attempts = attempts
        self.read = read
    }

    /// The identity of this device: on iPad, requests made for no tab send Safari's desktop User-Agent, as a new
    /// tab does.
    static func forDevice(model: String, isPad: Bool) -> TotusUserAgentIdentity {
        let desktop = TotusUserAgent.wantsDesktop(changedUserAgent: false, isPad: isPad)
        return TotusUserAgentIdentity(device: model,
                                      standardDesktopUserAgent: desktop ? UserAgent.desktopUserAgent() : nil)
    }

    func standardUserAgent() async throws -> String {
        if let standardDesktopUserAgent { return standardDesktopUserAgent }
        return try await mobileUserAgent()
    }

    /// The cached User-Agent, or the one WebKit reports now. Callers that arrive while WebKit is being asked
    /// wait for the same answer. Throws if WebKit gave no usable answer in `attempts` tries; the next call
    /// asks again.
    func mobileUserAgent() async throws -> String {
        if !cache.needsUpdate(device: device), let userAgent = cache.mobile {
            return userAgent
        }
        let task = reading ?? Task { [cache, device, attempts, read] in
            for _ in 0..<attempts {
                if let userAgent = await read(), cache.store(userAgent, device: device) {
                    return userAgent
                }
            }
            return nil
        }
        reading = task
        let userAgent = await task.value
        reading = nil
        guard let userAgent else { throw TotusNetworkError.userAgentUnavailable }
        return userAgent
    }
}

@MainActor
enum TotusUserAgentLearner {
    /// What WebKit reports as `navigator.userAgent` in a web view configured like Totus's tabs, or nil if it
    /// fails or does not answer within `timeout` seconds.
    static func read(timeout: TimeInterval) async -> String? {
        let once = Once()
        return await withCheckedContinuation { continuation in
            let finish: @MainActor @Sendable (String?) -> Void = { userAgent in
                guard !once.done else { return }
                once.done = true
                continuation.resume(returning: userAgent)
            }
            readFromWebKit { finish($0) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                finish(nil)
            }
        }
    }

    static func readFromWebKit(completion: @escaping @MainActor (String?) -> Void) {
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = TotusUserAgent.applicationName
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.evaluateJavaScript("navigator.userAgent") { result, _ in
            // Capturing the web view keeps it alive until WebKit answers.
            _ = webView
            completion(result as? String)
        }
    }

    @MainActor
    private final class Once {
        var done = false
    }
}
