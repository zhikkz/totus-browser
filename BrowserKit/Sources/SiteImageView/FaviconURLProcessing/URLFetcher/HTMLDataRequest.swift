// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

protocol HTMLDataRequest: Sendable {
    func fetchDataForURL(_ url: URL) async throws -> Data
#if TOTUS
    // TOTUS: the profile the request is made for; without one, nothing is sent (D20).
    var totusScope: SiteImageScope? { get }
#endif
}

#if TOTUS
extension HTMLDataRequest {
    var totusScope: SiteImageScope? { nil }
}
#endif

struct DefaultHTMLDataRequest: HTMLDataRequest {
    enum RequestConstants {
        static let timeout: TimeInterval = 5

        // swiftlint:disable line_length
        static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Safari/605.1.15"
        static let accept = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        // swiftlint:enable line_length
    }

#if TOTUS
    var totusScope: SiteImageScope?
#endif

    func fetchDataForURL(_ url: URL) async throws -> Data {
#if TOTUS
        // TOTUS: the proxy of the profile the request is made for and the web views' User-Agent, not an old
        // desktop Safari's; nothing is sent without them (D20).
        guard #available(iOS 17.0, *), let totusScope else { throw SiteImageError.invalidHTML }
        let configuration = URLSessionConfiguration.ephemeral
        let route = TotusProxyRoutes.shared.configure(configuration, forProfile: totusScope.profileID)
        guard let userAgent = try? await TotusNetwork.shared.userAgent(for: route) else {
            throw SiteImageError.invalidHTML
        }
#else
        let configuration = URLSessionConfiguration.ephemeral.withVPNProxy()
        let userAgent = RequestConstants.userAgent
#endif
        // Some websites (e.g. crates.io as a search engine) respond with 404 if we are missing the Accept header
        configuration.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept": RequestConstants.accept
        ]
        configuration.timeoutIntervalForRequest = RequestConstants.timeout
        configuration.multipathServiceType = .handover

        let urlSession = URLSession(configuration: configuration)

        do {
            let (data, _) = try await urlSession.data(from: url)
            return data
        } catch {
            throw SiteImageError.invalidHTML
        }
    }
}
