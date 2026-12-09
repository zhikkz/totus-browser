// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Shared
import UIKit
import WebKit

/// Reads the mobile User-Agent WebKit generates for Totus's web views and keeps it in `TotusUserAgentCache`, so
/// that requests made outside a web view send the same string without Totus composing it.
@MainActor
struct TotusUserAgentLearner {
    /// Hands the User-Agent of a web view configured like Totus's tabs to the completion, or nil if it can't be read.
    typealias Reader = @MainActor (_ completion: @escaping @MainActor (String?) -> Void) -> Void

    private let cache: TotusUserAgentCache
    private let device: String
    private let read: Reader

    init(cache: TotusUserAgentCache = TotusUserAgentCache(),
         device: String = UIDevice.current.model,
         read: @escaping Reader = TotusUserAgentLearner.readFromWebKit) {
        self.cache = cache
        self.device = device
        self.read = read
    }

    /// Reads the User-Agent unless the cache already holds one for this system and device, then calls `completion`.
    func learnIfNeeded(completion: @escaping @MainActor () -> Void = {}) {
        guard cache.needsUpdate(device: device) else {
            completion()
            return
        }
        read { [cache, device] userAgent in
            if let userAgent {
                cache.store(userAgent, device: device)
            }
            completion()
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
}
