// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation

/// The proxy UI tests give the default profile, with `LaunchArguments.TotusTestProxyPrefix` and a URL such as
/// `http://127.0.0.1:8080` or `socks5://user:password@127.0.0.1:1080`. Only the UI test app delegate reads it.
enum TotusTestProxyLaunch {
    static func proxy(from url: String) -> (settings: TotusProxySettings, credential: TotusProxyCredential?)? {
        guard let components = URLComponents(string: url),
              let kind = components.scheme.flatMap({ TotusProxySettings.Kind(rawValue: $0.lowercased()) }),
              let host = components.host,
              let port = components.port.flatMap({ UInt16(exactly: $0) }) else { return nil }
        let credential = components.user.map { TotusProxyCredential(username: $0, password: components.password ?? "") }
        let settings = TotusProxySettings(kind: kind, host: host, port: port, hasCredential: credential != nil)
        return settings.isValid ? (settings, credential) : nil
    }

    /// Gives the default profile the proxy in `arguments`, if they have one. Call it before the profile list is read.
    static func apply(arguments: [String],
                      store: TotusProfileStoring,
                      credentials: TotusProxyCredentialStoring) throws {
        let prefix = LaunchArguments.TotusTestProxyPrefix
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return }
        guard let proxy = proxy(from: String(argument.dropFirst(prefix.count))) else {
            throw TotusTestProxyLaunchError.invalid
        }
        var list = try store.load(recovering: credentials)
        var profile = list.defaultProfile
        profile.proxy = proxy.settings
        list.save(profile)
        _ = try store.save(list, setting: proxy.credential, for: profile.id, credentials: credentials)
    }
}

enum TotusTestProxyLaunchError: Error, Equatable {
    case invalid
}
