// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// What installing an extension in Totus means, shown before the person confirms: what WebKit does not support and
/// how its background runs.
struct TotusExtensionCompatibility: Equatable, Sendable {
    enum Note: Equatable, Sendable {
        /// WebKit has no blocking `webRequest`.
        case blockingWebRequest
        /// API permissions WebKit does not know; what needs them will not work.
        case unsupportedPermissions([String])
        /// The service worker background runs as a background page (D16).
        case backgroundAsPage
        /// The background was made to keep running; on iOS it stops when idle.
        case backgroundStopsWhenIdle
        /// The background cannot be made to run, so the extension is not installed.
        case backgroundCannotRun(TotusExtensionBackgroundRewrite.Error)
    }

    let notes: [Note]

    var canInstall: Bool {
        !notes.contains {
            if case .backgroundCannotRun = $0 { return true }
            return false
        }
    }

    /// `recognizedPermissions` are the permissions WebKit recognized in the manifest; `rewrite` is what
    /// `TotusExtensionBackgroundRewrite` made of its background.
    init(manifest: TotusExtensionManifest,
         recognizedPermissions: Set<String>,
         rewrite: Result<TotusExtensionBackgroundRewrite.Result?, TotusExtensionBackgroundRewrite.Error>) {
        var notes: [Note] = []
        if manifest.usesBlockingWebRequest {
            notes.append(.blockingWebRequest)
        }
        let unsupported = manifest.unsupportedPermissions(recognizedByWebKit: recognizedPermissions)
            .filter { $0 != "webRequestBlocking" }
        if !unsupported.isEmpty {
            notes.append(.unsupportedPermissions(unsupported))
        }
        switch rewrite {
        case .success(let result):
            if let result, result.scripts.contains(TotusExtensionBackgroundRewrite.shimPath) {
                notes.append(.backgroundAsPage)
            }
            if result?.madeNonPersistent == true {
                notes.append(.backgroundStopsWhenIdle)
            }
        case .failure(let error):
            notes.append(.backgroundCannotRun(error))
        }
        self.notes = notes
    }

    static func text(of note: Note) -> String {
        switch note {
        case .blockingWebRequest:
            return TotusStrings.Extensions.blockingWebRequest
        case .unsupportedPermissions(let permissions):
            return String(format: TotusStrings.Extensions.unsupportedPermissions,
                          permissions.joined(separator: TotusStrings.Extensions.listSeparator))
        case .backgroundAsPage:
            return TotusStrings.Extensions.backgroundAsPage
        case .backgroundStopsWhenIdle:
            return TotusStrings.Extensions.backgroundStopsWhenIdle
        case .backgroundCannotRun:
            return TotusStrings.Extensions.backgroundCannotRun
        }
    }
}
