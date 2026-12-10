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

    /// Headers that carry a Content-Security-Policy, enforced or report-only.
    static let policyHeaders: Set<String> = ["content-security-policy", "content-security-policy-report-only"]

    /// Where the page's Content-Security-Policy has the browser send violation reports: the `report-uri`
    /// addresses and `report-to` groups of the enforced and the report-only policy. Eruda's styles and
    /// console can cause violations, so a site with any of these may learn that the developer tools opened.
    var reportDestinations: [String] {
        headers
            .filter { Self.policyHeaders.contains($0.name.lowercased()) }
            .flatMap { Self.reportDestinations(inPolicy: $0.value) }
    }

    /// The `report-uri` and `report-to` values of a policy header, which may hold several policies.
    static func reportDestinations(inPolicy policy: String) -> [String] {
        policy.split(whereSeparator: { $0 == ";" || $0 == "," }).flatMap { directive -> [String] in
            let tokens = directive.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let name = tokens.first?.lowercased(), name == "report-uri" || name == "report-to" else {
                return []
            }
            return Array(tokens.dropFirst())
        }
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
