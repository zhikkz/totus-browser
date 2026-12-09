// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// The ad-block rules (EasyList, converted to WebKit content blocking rules) that ship in the app.
///
/// The file lives in `Totus/BlockLists/EasyList` with its licence. Totus never downloads it at runtime;
/// `scripts/totus/update_block_lists.py` refreshes it before releases.
struct TotusBundledAdBlockerList: Sendable {
    let url: URL?

    init(url: URL?) {
        self.url = url
    }

    init(bundle: Bundle = .main) {
        self.init(url: bundle.url(forResource: ASAdBlockerListFetcher.adBlockerRecordID, withExtension: "json"))
    }

    /// Changes with every build that could carry a different list, so startup checks the compiled rules again.
    func version(appVersion: String = AppInfo.appVersion, buildNumber: String = AppInfo.buildNumber) -> String? {
        guard let size = try? url?.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return "\(appVersion) (\(buildNumber)) \(size)"
    }
}

/// Reads the ad-block list from the app bundle instead of Remote Settings.
final class TotusBundledAdBlockerListFetcher: AdBlockerListFetcherProtocol {
    private let list: TotusBundledAdBlockerList
    private let logger: Logger

    init(list: TotusBundledAdBlockerList = TotusBundledAdBlockerList(), logger: Logger = DefaultLogger.shared) {
        self.list = list
        self.logger = logger
    }

    func fetchAdBlockerListJSON() async -> String? {
        guard let url = list.url else {
            logger.log("The app has no bundled ad-block list.", level: .warning, category: .adblock)
            return nil
        }
        let json = await Task.detached(priority: .utility) { () -> String? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return String(data: data, encoding: .utf8)
        }.value
        guard let json, !json.isEmpty else {
            logger.log("Could not read the bundled ad-block list.", level: .warning, category: .adblock)
            return nil
        }
        return json
    }
}
