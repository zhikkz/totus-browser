// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Common
import Foundation

/// The mobile User-Agent WebKit generated on this device, kept for requests made outside a web view (search
/// suggestions, image downloads). It is only valid for the system build and application name it was read with.
public struct TotusUserAgentCache: Sendable {
    public static let key = "TotusMobileUserAgent"

    private let defaults: UserDefaults
    private let systemBuild: String
    private let applicationName: String

    /// - Parameters:
    ///   - systemBuild: identifies the installed system, so an update (which may change the frozen version) invalidates
    ///     the entry.
    ///   - applicationName: the application name the web views use; an entry read with another one is ignored.
    public init(defaults: UserDefaults = UserDefaults(suiteName: AppInfo.sharedContainerIdentifier) ?? .standard,
                systemBuild: String = ProcessInfo.processInfo.operatingSystemVersionString,
                applicationName: String = TotusUserAgent.applicationName) {
        self.defaults = defaults
        self.systemBuild = systemBuild
        self.applicationName = applicationName
    }

    public var mobile: String? {
        return entry?["userAgent"]
    }

    /// Whether the User-Agent has to be read from WebKit again: there is no valid entry, or it was read on another
    /// kind of device (a backup restored from an iPhone to an iPad).
    public func needsUpdate(device: String) -> Bool {
        return entry?["device"] != device
    }

    /// Stores a User-Agent WebKit generated. Returns false, and stores nothing, if it does not end with the
    /// application name, which means WebKit did not use it.
    @discardableResult
    public func store(_ userAgent: String, device: String) -> Bool {
        guard userAgent.hasSuffix(" " + applicationName) else { return false }
        defaults.set(["system": systemBuild, "device": device, "userAgent": userAgent], forKey: Self.key)
        return true
    }

    private var entry: [String: String]? {
        guard let entry = defaults.dictionary(forKey: Self.key) as? [String: String],
              entry["system"] == systemBuild,
              let userAgent = entry["userAgent"],
              userAgent.hasSuffix(" " + applicationName)
        else { return nil }
        return entry
    }
}
#endif
