// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
import Foundation

/// Gets an extension's package from its store page, only once the person taps "Add to Totus": the Chrome Web Store
/// serves the package itself; Firefox Add-ons names the file in the add-on's details, and the file has to match the
/// SHA-256 the details give.
enum TotusExtensionDownload {
    /// Sends one request, as the tab the store page is in would.
    typealias Fetch = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    enum Error: Swift.Error, Equatable, Sendable {
        case failed
        case tooLarge
        case checksumMismatch
        /// The store answered without a package, as the Chrome Web Store does for an extension that needs a newer
        /// Chrome than the one it was told.
        case nothingOffered
    }

    static let maxPackageSize = 256 << 20

    @MainActor
    static func package(for link: TotusExtensionStoreLink,
                        maxSize: Int = maxPackageSize,
                        fetch: Fetch) async throws -> Data {
        guard let url = link.requestURL else { throw Error.failed }
        let data = try await successful(fetch(URLRequest(url: url)), maxSize: maxSize)
        guard case .firefoxAddons = link else { return data }
        let file = try TotusFirefoxAddonFile(details: data)
        let package = try await successful(fetch(URLRequest(url: file.url)), maxSize: maxSize)
        if let sha256 = file.sha256, sha256 != hex(SHA256.hash(data: package)) {
            throw Error.checksumMismatch
        }
        return package
    }

    private static func successful(_ result: (Data, URLResponse), maxSize: Int) throws -> Data {
        let (data, response) = result
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw Error.failed
        }
        guard data.count <= maxSize else { throw Error.tooLarge }
        guard !data.isEmpty else { throw Error.nothingOffered }
        return data
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
