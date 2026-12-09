// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Foundation

/// The parts of Safari's User-Agent that Totus supplies. WebKit writes the rest, the device and the system version
/// (which it freezes from iOS 26 on), so the result matches Safari on the same device.
public enum TotusUserAgent {
    /// Safari's version token: the major and minor system version, without the patch number.
    public static func safariVersion(_ systemVersion: OperatingSystemVersion) -> String {
        return "\(systemVersion.majorVersion).\(systemVersion.minorVersion)"
    }

    /// What Mobile Safari puts after `(KHTML, like Gecko)`; set as the web views' `applicationNameForUserAgent`.
    public static func applicationName(safariVersion: String) -> String {
        return "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
    }

    /// What Safari puts after `(KHTML, like Gecko)` when it requests a desktop site.
    public static func desktopApplicationName(safariVersion: String) -> String {
        return "Version/\(safariVersion) Safari/605.1.15"
    }

    public static var applicationName: String {
        return applicationName(safariVersion: currentSafariVersion)
    }

    public static var desktopApplicationName: String {
        return desktopApplicationName(safariVersion: currentSafariVersion)
    }

    /// Whether a tab asks for the desktop site: iPad does by default, iPhone only when the user asks, and the
    /// "request desktop/mobile site" toggle flips the default.
    public static func wantsDesktop(changedUserAgent: Bool, isPad: Bool) -> Bool {
        return changedUserAgent != isPad
    }

    private static var currentSafariVersion: String {
        return safariVersion(ProcessInfo.processInfo.operatingSystemVersion)
    }
}
#endif
