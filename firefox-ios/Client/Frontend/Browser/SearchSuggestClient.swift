// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared

let SearchSuggestClientErrorDomain = "org.mozilla.firefox.SearchSuggestClient"
let SearchSuggestClientErrorInvalidEngine = 0
let SearchSuggestClientErrorInvalidResponse = 1

/*
 * Clients of SearchSuggestionClient should retain the object during the
 * lifetime of the search suggestion query, as requests are canceled during destruction.
 *
 * Query callbacks that must run even if they are cancelled should wrap their contents in `withExtendendLifetime`.
 */
// TODO: FXIOS-14199 - SearchSuggestClient shouldn't be @unchecked Sendable
final class SearchSuggestClient: @unchecked Sendable {
    fileprivate let searchEngine: OpenSearchEngine
    fileprivate let userAgent: String
    fileprivate var task: URLSessionTask?
#if TOTUS
    private var pendingQuery: Task<Void, Never>?
#endif

#if TOTUS
    // TOTUS: a session for the profile of the window searched in, through its proxy; replaced when either changes.
    var totusWindow: WindowUUID?
    private lazy var sessionSlot = TotusSessionSlot(
        makeConfiguration: { URLSessionConfiguration.ephemeralMPTCP },
        makeSession: { [userAgent = self.userAgent] in makeURLSession(userAgent: userAgent, configuration: $0) }
    )
    /// The session the query being started was prepared for.
    private var querySession: URLSession?
    private var urlSession: URLSession { querySession ?? sessionSlot.session(forWindow: totusWindow).session }
#else
    fileprivate lazy var urlSession: URLSession = makeURLSession(
        userAgent: self.userAgent,
        configuration: URLSessionConfiguration.ephemeralMPTCP.withVPNProxy()
    )
#endif

    init(searchEngine: OpenSearchEngine, userAgent: String) {
        self.searchEngine = searchEngine
        self.userAgent = userAgent
    }

    func query(
        _ query: String,
        callback: @escaping @Sendable (_ response: [String]?, _ error: NSError?) -> Void
    ) {
        let url = searchEngine.suggestURLForQuery(query)
        if url == nil {
            let error = NSError(
                domain: SearchSuggestClientErrorDomain,
                code: SearchSuggestClientErrorInvalidEngine,
                userInfo: nil
            )
            callback(nil, error)
            return
        }

#if TOTUS
        // TOTUS: sent once the User-Agent WebKit generated is known, and never without it.
        pendingQuery?.cancel()
        let (session, route) = sessionSlot.session(forWindow: totusWindow)
        pendingQuery = Task { @MainActor [weak self] in
            do {
                let request = try await TotusNetwork.shared.prepare(URLRequest(url: url!), route: route)
                guard !Task.isCancelled else { return }
                self?.querySession = session
                self?.startTask(with: request, callback: callback)
                self?.querySession = nil
            } catch {
                callback(nil, error as NSError)
            }
        }
#else
        startTask(with: URLRequest(url: url!), callback: callback)
#endif
    }

    private func startTask(
        with request: URLRequest,
        callback: @escaping @Sendable (_ response: [String]?, _ error: NSError?) -> Void
    ) {
        task = urlSession.dataTask(with: request) { [weak self] (data, response, error) in
            if let error = error {
                callback(nil, error as NSError?)
                return
            }

            guard let data = data,
                  validatedHTTPResponse(response, statusCode: 200..<300) != nil
            else {
                self?.handleInvalidResponseError(callback: callback)
                return
            }

            let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
            let array = json as? [Any]

            // The response will be of the following format:
            //    ["foobar",["foobar","foobar2000 mac","foobar skins",...]]
            // That is, an array of at least two elements: the search term and an array of suggestions.

            if array?.count ?? 0 < 2 {
                self?.handleInvalidResponseError(callback: callback)
                return
            }

            guard let suggestions = array?[1] as? [String] else {
                self?.handleInvalidResponseError(callback: callback)
                return
            }

            callback(suggestions, nil)
        }
        task?.resume()
    }

    private func handleInvalidResponseError(callback: @escaping (_ response: [String]?, _ error: NSError?) -> Void) {
        let error = NSError(
            domain: SearchSuggestClientErrorDomain,
            code: SearchSuggestClientErrorInvalidResponse,
            userInfo: nil
        )
        callback(nil, error)
    }

    func cancelPendingRequest() {
#if TOTUS
        pendingQuery?.cancel()
#endif
        task?.cancel()
    }
}
