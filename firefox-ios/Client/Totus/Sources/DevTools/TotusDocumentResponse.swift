// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The response a tab's main document was loaded from, as WebKit reported it.
struct TotusDocumentResponse: Equatable, Sendable {
    struct Header: Hashable, Sendable {
        let name: String
        let value: String
    }

    /// Headers that carry cookies, HttpOnly ones included. The page's scripts never see them, so neither does
    /// the in-page panel.
    static let cookieHeaders: Set<String> = ["set-cookie", "set-cookie2"]

    let url: String
    let statusCode: Int?
    let mimeType: String?
    /// Sorted by name.
    let headers: [Header]

    init(url: String, statusCode: Int?, mimeType: String?, headers: [Header]) {
        self.url = url
        self.statusCode = statusCode
        self.mimeType = mimeType
        self.headers = headers.sorted {
            ($0.name.lowercased(), $0.value) < ($1.name.lowercased(), $1.value)
        }
    }

    init(response: URLResponse) {
        let http = response as? HTTPURLResponse
        let headers = (http?.allHeaderFields ?? [:]).compactMap { name, value -> Header? in
            guard let name = name as? String else { return nil }
            return Header(name: name, value: "\(value)")
        }
        self.init(url: response.url?.absoluteString ?? "",
                  statusCode: http?.statusCode,
                  mimeType: response.mimeType,
                  headers: headers)
    }

    var pageHeaders: [Header] {
        headers.filter { !Self.cookieHeaders.contains($0.name.lowercased()) }
    }

    /// The value handed to the in-page panel's `setDocument`.
    var pageValue: [String: Any] {
        var pageHeaderValues = [String: String]()
        for header in pageHeaders {
            pageHeaderValues[header.name] = header.value
        }
        return [
            "url": url,
            "status": statusCode.map { $0 as Any } ?? NSNull(),
            "mimeType": mimeType ?? "",
            "headers": pageHeaderValues
        ]
    }
}
