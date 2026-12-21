// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Shared

/// The privacy self-check page, `internal://local/totus/self-check`: it checks in the page itself what the pages of
/// its tab's profile can use, so it shows what WebKit really gives them. It connects nowhere.
final class TotusSelfCheckHandler: InternalSchemeResponse {
    static let path = "totus/self-check"
    static let url = URL(string: "\(InternalURL.baseUrl)/\(path)")
    static let stringsPlaceholder = "__TOTUS_SELF_CHECK_STRINGS__"
    /// No request leaves the page; its script, styles and worker are inline.
    static let contentSecurityPolicy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
        + "worker-src blob:; frame-src 'self' about:; base-uri 'none'; form-action 'none'"

    private let loadTemplate: () -> String?

    init(loadTemplate: @escaping () -> String? = TotusSelfCheckHandler.bundledTemplate) {
        self.loadTemplate = loadTemplate
    }

    func response(forRequest request: URLRequest, useOldErrorPage: Bool) -> (URLResponse, Data)? {
        guard let url = request.url,
              let template = loadTemplate(),
              let page = Self.page(from: template),
              let response = HTTPURLResponse(url: url,
                                             statusCode: 200,
                                             httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "text/html; charset=utf-8",
                                                            "Content-Security-Policy": Self.contentSecurityPolicy,
                                                            "Cache-Control": "no-store"])
        else { return nil }
        return (response, Data(page.utf8))
    }

    /// The template with the page's strings in place of the placeholder, which must be there once.
    static func page(from template: String,
                     strings: [String: String] = TotusSelfCheckHandler.strings) -> String? {
        let parts = template.components(separatedBy: stringsPlaceholder)
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        guard parts.count == 2,
              let json = try? JSONSerialization.data(withJSONObject: strings, options: options),
              let object = String(data: json, encoding: .utf8)?.replacingOccurrences(of: "</", with: "<\\/")
        else { return nil }
        return parts[0] + object + parts[1]
    }

    static var strings: [String: String] {
        typealias Strings = TotusStrings.SelfCheck
        return ["title": Strings.title,
                "intro": Strings.intro,
                "webRTCHeading": Strings.webRTCHeading,
                "checking": Strings.checking,
                "page": Strings.page,
                "blankFrame": Strings.blankFrame,
                "sourceFrame": Strings.sourceFrame,
                "markupFrame": Strings.markupFrame,
                "nestedFrame": Strings.nestedFrame,
                "worker": Strings.worker,
                "available": Strings.available,
                "off": Strings.off,
                "unknown": Strings.unknown,
                "allOff": Strings.allOff,
                "someOn": Strings.someOn,
                "mixed": Strings.mixed,
                "candidates": Strings.candidates,
                "valuesHeading": Strings.valuesHeading,
                "valuesNote": Strings.valuesNote,
                "valuesLimits": Strings.valuesLimits,
                "timeZone": Strings.timeZone,
                "language": Strings.language,
                "cores": Strings.cores,
                "userAgent": Strings.userAgent,
                "canvas": Strings.canvas,
                "webGL": Strings.webGL,
                "same": Strings.same,
                "differs": Strings.differs,
                "linksHeading": Strings.linksHeading,
                "linksNote": Strings.linksNote]
    }

    static func bundledTemplate() -> String? {
        Bundle.main.url(forResource: "TotusSelfCheck", withExtension: "html")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
