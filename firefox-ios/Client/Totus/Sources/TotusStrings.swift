// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

// swiftlint:disable line_length
/// Text for Totus features, from `Totus.strings` in `Totus/Resources`. English and Simplified Chinese are kept
/// complete; other languages fall back to the English value given here.
enum TotusStrings {
    static let table = "Totus"

    enum Settings {
        /// Takes the upstream version, such as 163.0.
        static let upstreamVersion = NSLocalizedString(
            "Settings.Version.Upstream",
            tableName: TotusStrings.table,
            value: "upstream %@",
            comment: "Settings > About: the upstream version Totus is built from, after the app version.")
    }

    enum DevTools {
        static let title = NSLocalizedString(
            "DevTools.Title",
            tableName: TotusStrings.table,
            value: "Developer Tools",
            comment: "Title of the developer tools: the menu item, the panel and the Settings section.")
        static let showInPage = NSLocalizedString(
            "DevTools.ShowInPage",
            tableName: TotusStrings.table,
            value: "Show Eruda in Page",
            comment: "Developer tools panel: button that opens Eruda, the in-page developer console.")
        static let showInPageFooter = NSLocalizedString(
            "DevTools.ShowInPage.Footer",
            tableName: TotusStrings.table,
            value: "Eruda runs inside the page, with console, elements, network and storage panels. Pages can detect it.",
            comment: "Developer tools panel: note under the button that opens Eruda.")
        enum Reports {
            static let title = NSLocalizedString(
                "DevTools.Reports.Title",
                tableName: TotusStrings.table,
                value: "This Site May Receive Violation Reports",
                comment: "Alert before Eruda opens on a page whose Content Security Policy reports violations.")
            static let message = NSLocalizedString(
                "DevTools.Reports.Message",
                tableName: TotusStrings.table,
                value: "This page’s Content Security Policy reports violations to the site. Eruda can cause violations, so the site may learn that the developer tools are open.",
                comment: "Alert before Eruda opens on a page whose Content Security Policy reports violations.")
            static let open = NSLocalizedString(
                "DevTools.Reports.Open",
                tableName: TotusStrings.table,
                value: "Open Anyway",
                comment: "Button in the violation reports alert that opens Eruda.")
            static let cancel = NSLocalizedString(
                "DevTools.Reports.Cancel",
                tableName: TotusStrings.table,
                value: "Cancel",
                comment: "Button in the violation reports alert that leaves Eruda closed.")
        }
        static let toggleKeyCommand = NSLocalizedString(
            "DevTools.KeyCommand.Toggle",
            tableName: TotusStrings.table,
            value: "Show or Hide Eruda",
            comment: "Keyboard shortcut title that shows or hides Eruda in the current page.")
        static let hideInPage = NSLocalizedString(
            "DevTools.HideInPage",
            tableName: TotusStrings.table,
            value: "Hide Eruda Panel",
            comment: "Developer tools panel: button that hides Eruda's panel in the page; its floating button stays if it is shown.")
        static let closeInPage = NSLocalizedString(
            "DevTools.CloseInPage",
            tableName: TotusStrings.table,
            value: "Close Eruda",
            comment: "Developer tools panel: button that removes Eruda from the page and stops starting it in this tab.")
        static let closeFooter = NSLocalizedString(
            "DevTools.CloseInPage.Footer",
            tableName: TotusStrings.table,
            value: "Closing Eruda removes it from this page, and the next pages in this tab do not start it until you show it again.",
            comment: "Developer tools panel: note under the button that closes Eruda.")
        static let closeFooterEveryPage = NSLocalizedString(
            "DevTools.CloseInPage.Footer.EveryPage",
            tableName: TotusStrings.table,
            value: "“Start on Every Page” is on: closing Eruda applies to this tab only, until you show it again or the app restarts. Other tabs keep starting it.",
            comment: "Developer tools panel: note under the button that closes Eruda, when the Start on Every Page setting is on.")
        enum CloseLeftovers {
            static let title = NSLocalizedString(
                "DevTools.CloseInPage.Leftovers.Title",
                tableName: TotusStrings.table,
                value: "Eruda Was Not Fully Removed",
                comment: "Alert after Eruda was closed but some of the page's functions it replaced could not be restored.")
            static let message = NSLocalizedString(
                "DevTools.CloseInPage.Leftovers.Message",
                tableName: TotusStrings.table,
                value: "These are still not as the page had them: %@. The page will reload.",
                comment: "Alert after Eruda was closed but some of the page's functions it replaced could not be restored. %@ is a list of names such as console.log, fetch.")
            static let reload = NSLocalizedString(
                "DevTools.CloseInPage.Leftovers.Reload",
                tableName: TotusStrings.table,
                value: "Reload",
                comment: "Button in the alert after Eruda was not fully removed: reloads the page.")
        }
        static let noPage = NSLocalizedString(
            "DevTools.NoPage",
            tableName: TotusStrings.table,
            value: "Open a web page to use the developer tools.",
            comment: "Developer tools panel: shown when the current tab has no web page.")
        static let done = NSLocalizedString(
            "DevTools.Done",
            tableName: TotusStrings.table,
            value: "Done",
            comment: "Developer tools panel: button that closes the panel.")
        static let reload = NSLocalizedString(
            "DevTools.Reload",
            tableName: TotusStrings.table,
            value: "Reload",
            comment: "Developer tools panel: button that reads the data again.")
        static let copy = NSLocalizedString(
            "DevTools.Copy",
            tableName: TotusStrings.table,
            value: "Copy",
            comment: "Developer tools panel: button that copies text.")
        static let save = NSLocalizedString(
            "DevTools.Save",
            tableName: TotusStrings.table,
            value: "Save",
            comment: "Developer tools panel: button that saves an edited cookie or storage item.")
        static let delete = NSLocalizedString(
            "DevTools.Delete",
            tableName: TotusStrings.table,
            value: "Delete",
            comment: "Developer tools panel: button that deletes a cookie or storage item.")
        static let empty = NSLocalizedString(
            "DevTools.Empty",
            tableName: TotusStrings.table,
            value: "Empty",
            comment: "Developer tools panel: shown for a list with no items.")
        static let error = NSLocalizedString(
            "DevTools.Error",
            tableName: TotusStrings.table,
            value: "Couldn’t read it: %@",
            comment: "Developer tools panel: an error. %@ is the error message.")

        enum Response {
            static let title = NSLocalizedString(
                "DevTools.Response.Title",
                tableName: TotusStrings.table,
                value: "Response",
                comment: "Developer tools: the server's response for the page.")
            static let missing = NSLocalizedString(
                "DevTools.Response.Missing",
                tableName: TotusStrings.table,
                value: "No response was recorded for this page. Reload the page to record it.",
                comment: "Developer tools: shown when the app has no response for the page.")
            static let url = NSLocalizedString(
                "DevTools.Response.URL",
                tableName: TotusStrings.table,
                value: "URL",
                comment: "Developer tools: the address of the response.")
            static let status = NSLocalizedString(
                "DevTools.Response.Status",
                tableName: TotusStrings.table,
                value: "Status",
                comment: "Developer tools: the HTTP status code.")
            static let mimeType = NSLocalizedString(
                "DevTools.Response.MIMEType",
                tableName: TotusStrings.table,
                value: "MIME Type",
                comment: "Developer tools: the MIME type of the response.")
            static let headers = NSLocalizedString(
                "DevTools.Response.Headers",
                tableName: TotusStrings.table,
                value: "Headers",
                comment: "Developer tools: the HTTP headers of the response.")
            static let resources = NSLocalizedString(
                "DevTools.Response.Resources",
                tableName: TotusStrings.table,
                value: "Resources",
                comment: "In-page developer tools: list of what the page loaded.")
            static let resourcesNote = NSLocalizedString(
                "DevTools.Response.Resources.Note",
                tableName: TotusStrings.table,
                value: "From the browser’s resource timing. Response bodies, and some status codes, are not available to the page.",
                comment: "In-page developer tools: note above the list of what the page loaded.")
            static let type = NSLocalizedString(
                "DevTools.Response.Type",
                tableName: TotusStrings.table,
                value: "Type",
                comment: "In-page developer tools: column with the kind of resource, such as script or img.")
            static let size = NSLocalizedString(
                "DevTools.Response.Size",
                tableName: TotusStrings.table,
                value: "Size",
                comment: "In-page developer tools: column with the size of a resource.")
            static let time = NSLocalizedString(
                "DevTools.Response.Time",
                tableName: TotusStrings.table,
                value: "Time",
                comment: "In-page developer tools: column with how long a resource took to load.")
        }

        enum Source {
            static let title = NSLocalizedString(
                "DevTools.Source.Title",
                tableName: TotusStrings.table,
                value: "Page Source",
                comment: "Developer tools: the page's HTML.")
            static let dom = NSLocalizedString(
                "DevTools.Source.DOM",
                tableName: TotusStrings.table,
                value: "Current DOM",
                comment: "Developer tools: the page's HTML as scripts have changed it.")
            static let original = NSLocalizedString(
                "DevTools.Source.Original",
                tableName: TotusStrings.table,
                value: "Original HTML",
                comment: "Developer tools: the HTML as the server sent it.")
            static let load = NSLocalizedString(
                "DevTools.Source.Load",
                tableName: TotusStrings.table,
                value: "Load Original HTML",
                comment: "Developer tools: button that requests the page again to show the HTML the server sends.")
            static let originalFooter = NSLocalizedString(
                "DevTools.Source.Original.Footer",
                tableName: TotusStrings.table,
                value: "Requests the address again with this tab’s cookies, as a reload would. Avoid it on pages that change something when they load.",
                comment: "Developer tools: note under the button that requests the page again.")
        }

        enum Cookies {
            static let title = NSLocalizedString(
                "DevTools.Cookies.Title",
                tableName: TotusStrings.table,
                value: "Cookies",
                comment: "Developer tools: the site's cookies.")
            static let footer = NSLocalizedString(
                "DevTools.Cookies.Footer",
                tableName: TotusStrings.table,
                value: "Includes HttpOnly cookies, which neither the page’s scripts nor Eruda can see.",
                comment: "Developer tools: note under the list of cookies.")
            static let add = NSLocalizedString(
                "DevTools.Cookies.Add",
                tableName: TotusStrings.table,
                value: "Add Cookie",
                comment: "Developer tools: button that adds a cookie.")
            static let name = NSLocalizedString(
                "DevTools.Cookies.Name",
                tableName: TotusStrings.table,
                value: "Name",
                comment: "Developer tools: the name of a cookie or storage item.")
            static let value = NSLocalizedString(
                "DevTools.Cookies.Value",
                tableName: TotusStrings.table,
                value: "Value",
                comment: "Developer tools: the value of a cookie or storage item.")
            static let domain = NSLocalizedString(
                "DevTools.Cookies.Domain",
                tableName: TotusStrings.table,
                value: "Domain",
                comment: "Developer tools: the domain of a cookie.")
            static let path = NSLocalizedString(
                "DevTools.Cookies.Path",
                tableName: TotusStrings.table,
                value: "Path",
                comment: "Developer tools: the path of a cookie.")
            static let expires = NSLocalizedString(
                "DevTools.Cookies.Expires",
                tableName: TotusStrings.table,
                value: "Expires",
                comment: "Developer tools: when a cookie expires.")
            static let session = NSLocalizedString(
                "DevTools.Cookies.Session",
                tableName: TotusStrings.table,
                value: "When the session ends",
                comment: "Developer tools: expiry of a cookie that is deleted when the browser session ends.")
        }

        enum Storage {
            static let title = NSLocalizedString(
                "DevTools.Storage.Title",
                tableName: TotusStrings.table,
                value: "Storage",
                comment: "Developer tools: the page's local storage, session storage and IndexedDB.")
            static let recordsFooter = NSLocalizedString(
                "DevTools.Storage.Records.Footer",
                tableName: TotusStrings.table,
                value: "Shows up to %d records of each object store.",
                comment: "Developer tools: note under IndexedDB. %d is a number of records.")
        }

        enum Console {
            static let title = NSLocalizedString(
                "DevTools.Console.Title",
                tableName: TotusStrings.table,
                value: "Run JavaScript",
                comment: "Developer tools: runs code in the page.")
            static let run = NSLocalizedString(
                "DevTools.Console.Run",
                tableName: TotusStrings.table,
                value: "Run",
                comment: "Developer tools: button that runs the code.")
            static let footer = NSLocalizedString(
                "DevTools.Console.Footer",
                tableName: TotusStrings.table,
                value: "Runs in the page’s own context, like the Safari console. An expression’s value is shown as JSON; statements can use return and await.",
                comment: "Developer tools: note under the code editor.")
            static let result = NSLocalizedString(
                "DevTools.Console.Result",
                tableName: TotusStrings.table,
                value: "Result",
                comment: "Developer tools: the value the code returned.")
        }

        enum Settings {
            static let everyPage = NSLocalizedString(
                "DevTools.Settings.EveryPage",
                tableName: TotusStrings.table,
                value: "Start on Every Page",
                comment: "Settings > Developer Tools: switch that starts Eruda on every page.")
            static let everyPageStatus = NSLocalizedString(
                "DevTools.Settings.EveryPage.Status",
                tableName: TotusStrings.table,
                value: "Starts Eruda as each page begins to load, so its console records the earliest output. Pages can detect it.",
                comment: "Settings > Developer Tools: description of the switch that starts Eruda on every page.")
            static let entryButton = NSLocalizedString(
                "DevTools.Settings.EntryButton",
                tableName: TotusStrings.table,
                value: "Show Floating Button",
                comment: "Settings > Developer Tools: switch that shows Eruda's floating button.")
            static let entryButtonStatus = NSLocalizedString(
                "DevTools.Settings.EntryButton.Status",
                tableName: TotusStrings.table,
                value: "Shows Eruda’s button on pages where it runs.",
                comment: "Settings > Developer Tools: description of the floating button switch.")
            static let webInspector = NSLocalizedString(
                "DevTools.Settings.WebInspector",
                tableName: TotusStrings.table,
                value: "Allow Web Inspector",
                comment: "Settings > Developer Tools: switch that lets Safari on a Mac inspect the app's pages.")
            static let webInspectorStatus = NSLocalizedString(
                "DevTools.Settings.WebInspector.Status",
                tableName: TotusStrings.table,
                value: "Lets Safari on a connected Mac inspect this app’s pages from its Develop menu.",
                comment: "Settings > Developer Tools: description of the Web Inspector switch.")
        }
    }

    enum Profiles {
        static let title = NSLocalizedString(
            "Profiles.Title",
            tableName: TotusStrings.table,
            value: "Profiles",
            comment: "Settings > Profiles: the Settings row and the title of the page that lists the profiles.")
        static let defaultName = NSLocalizedString(
            "Profiles.DefaultName",
            tableName: TotusStrings.table,
            value: "Default",
            comment: "Settings > Profiles: name of the default profile while the user has not named it.")
        static let footer = NSLocalizedString(
            "Profiles.Footer",
            tableName: TotusStrings.table,
            value: "Each profile has its own cookies, website data, history and proxy. New tabs open in the profile of the tab you selected last. A profile other than the default has its own bookmarks and pinned sites unless you set it to share the default profile’s.",
            comment: "Settings > Profiles: note under the list of profiles.")
        static let direct = NSLocalizedString(
            "Profiles.Direct",
            tableName: TotusStrings.table,
            value: "Direct connection",
            comment: "Settings > Profiles: shown under a profile that uses no proxy.")
        static let add = NSLocalizedString(
            "Profiles.Add",
            tableName: TotusStrings.table,
            value: "New Profile",
            comment: "Settings > Profiles: the button that adds a profile, and the title of the editor of a new profile.")
        static let edit = NSLocalizedString(
            "Profiles.Edit",
            tableName: TotusStrings.table,
            value: "Edit Profile",
            comment: "Settings > Profiles > profile editor: title of the editor of an existing profile.")
        static let openNewTab = NSLocalizedString(
            "Profiles.OpenNewTab",
            tableName: TotusStrings.table,
            value: "Open New Tab",
            comment: "Settings > Profiles: button that opens a new tab in a profile and closes Settings.")
        static let duplicate = NSLocalizedString(
            "Profiles.Duplicate",
            tableName: TotusStrings.table,
            value: "Duplicate",
            comment: "Settings > Profiles: action that adds a profile with the same settings and proxy as another, but none of its data.")
        static let copyName = NSLocalizedString(
            "Profiles.CopyName",
            tableName: TotusStrings.table,
            value: "%@ Copy",
            comment: "Settings > Profiles: name of a duplicated profile. Takes the name of the profile it copies.")
        static let delete = NSLocalizedString(
            "Profiles.Delete",
            tableName: TotusStrings.table,
            value: "Delete",
            comment: "Settings > Profiles: action that deletes a profile.")
        static let deleteTitle = NSLocalizedString(
            "Profiles.Delete.Title",
            tableName: TotusStrings.table,
            value: "Delete “%@”?",
            comment: "Settings > Profiles: title of the alert before a profile is deleted. Takes the profile's name.")
        static let deleteMessage = NSLocalizedString(
            "Profiles.Delete.Message",
            tableName: TotusStrings.table,
            value: "Its tabs, cookies and other website data, and its proxy password are deleted from this device. This can’t be undone.",
            comment: "Settings > Profiles: message of the alert before a profile is deleted.")
        static let deleteConfirm = NSLocalizedString(
            "Profiles.Delete.Confirm",
            tableName: TotusStrings.table,
            value: "Delete Profile",
            comment: "Settings > Profiles: button in the alert that deletes the profile.")
        static let cancel = NSLocalizedString(
            "Profiles.Cancel",
            tableName: TotusStrings.table,
            value: "Cancel",
            comment: "Settings > Profiles: button that closes the editor or an alert without changing anything.")
        static let save = NSLocalizedString(
            "Profiles.Save",
            tableName: TotusStrings.table,
            value: "Save",
            comment: "Settings > Profiles > profile editor: button that saves the profile.")
        static let ok = NSLocalizedString(
            "Profiles.OK",
            tableName: TotusStrings.table,
            value: "OK",
            comment: "Settings > Profiles: button that closes an error alert.")
        static let openSelfCheck = NSLocalizedString(
            "Profiles.OpenSelfCheck",
            tableName: TotusStrings.table,
            value: "Open Privacy Self-Check",
            comment: "Settings > Profiles: context menu item that opens the privacy self-check page in a new tab of the profile.")
        static let pagesRefusedTitle = NSLocalizedString(
            "Profiles.PagesRefused.Title",
            tableName: TotusStrings.table,
            value: "Pages Can’t Open in This Profile",
            comment: "Alert when a profile with a proxy can't open pages because WebKit can't turn off a feature that connects around the proxy.")
        static let pagesRefusedMessage = NSLocalizedString(
            "Profiles.PagesRefused.Message",
            tableName: TotusStrings.table,
            value: "This profile uses a proxy, but this version of iOS gives Totus no way to turn off %@, which would connect around the proxy and reveal your real IP address. So this profile opens no web pages. Remove its proxy, or use another profile.",
            comment: "Alert when a profile with a proxy can't open pages. %@ is the list of features WebKit can't turn off, such as WebRTC.")
        static let timeZoneRefusedMessage = NSLocalizedString(
            "Profiles.TimeZoneRefused.Message",
            tableName: TotusStrings.table,
            value: "This profile gives web pages the time zone %@, but this version of iOS gives Totus no way to set it for them. They would read the device’s own time zone, which may not match the rest of the profile, so this profile opens no web pages. Turn off its time zone, or use another profile.",
            comment: "Alert when a profile with its own time zone can't open pages because WebKit can't give pages that time zone. %@ is the time zone, such as Europe/Paris.")
        static let safariBypassTitle = NSLocalizedString(
            "Profiles.SafariBypass.Title",
            tableName: TotusStrings.table,
            value: "Can’t Open in Safari",
            comment: "Alert when a link (a calendar or a configuration profile) would open in Safari, which does not use the tab's proxy.")
        static let safariBypassMessage = NSLocalizedString(
            "Profiles.SafariBypass.Message",
            tableName: TotusStrings.table,
            value: "This tab’s profile uses a proxy. Safari does not go through Totus’s proxies, so it would connect to the site directly.",
            comment: "Alert when a link would open in Safari, which does not use the tab's proxy: why it is not opened.")
        static let safariBypassConfigurationProfileMessage = NSLocalizedString(
            "Profiles.SafariBypass.ConfigurationProfileMessage",
            tableName: TotusStrings.table,
            value: "This profile uses a proxy, so the file can’t be handed to Safari to install. Open this link in a profile that doesn’t use a proxy.",
            comment: "Alert when a configuration profile (.mobileconfig) would be installed through Safari, which does not use the tab's proxy.")
        static let trayAllProfiles = NSLocalizedString(
            "Profiles.Tray.AllProfiles",
            tableName: TotusStrings.table,
            value: "All Profiles",
            comment: "Tab tray: the choice in the profile menu at the top that lists the tabs of every profile.")
        static let trayPickerLabel = NSLocalizedString(
            "Profiles.Tray.PickerLabel",
            tableName: TotusStrings.table,
            value: "Profile: %@",
            comment: "Tab tray: accessibility label of the profile menu at the top. %@ is the profile shown, or All Profiles.")
        static let trayPickerHint = NSLocalizedString(
            "Profiles.Tray.PickerHint",
            tableName: TotusStrings.table,
            value: "Chooses which profile’s tabs are shown. Choosing a profile switches this window to it.",
            comment: "Tab tray: accessibility hint of the profile menu at the top.")
        static let trayTabProfile = NSLocalizedString(
            "Profiles.Tray.TabProfile",
            tableName: TotusStrings.table,
            value: "%1$@, profile %2$@",
            comment: "Tab tray, listing the tabs of every profile: accessibility label of a tab. %1$@ is the tab's title, %2$@ its profile's name.")
        static let traySwitched = NSLocalizedString(
            "Profiles.Tray.Switched",
            tableName: TotusStrings.table,
            value: "Switched to profile %@",
            comment: "Toast after choosing, in the tab tray, a tab of another profile: the window now uses that profile. %@ is its name.")
        static let saveFailed = NSLocalizedString(
            "Profiles.SaveFailed",
            tableName: TotusStrings.table,
            value: "The profile could not be saved.",
            comment: "Settings > Profiles: error when a profile or its proxy password cannot be saved.")
        static let removeFailed = NSLocalizedString(
            "Profiles.RemoveFailed",
            tableName: TotusStrings.table,
            value: "The profile could not be deleted.",
            comment: "Settings > Profiles: error when a profile cannot be deleted.")
        static let name = NSLocalizedString(
            "Profiles.Name",
            tableName: TotusStrings.table,
            value: "Name",
            comment: "Settings > Profiles > profile editor: placeholder of the name field.")
        static let color = NSLocalizedString(
            "Profiles.Color",
            tableName: TotusStrings.table,
            value: "Color",
            comment: "Settings > Profiles > profile editor: label of the color choice.")
        static let note = NSLocalizedString(
            "Profiles.Note",
            tableName: TotusStrings.table,
            value: "Note",
            comment: "Settings > Profiles > profile editor: placeholder of the note field.")
        static let proxy = NSLocalizedString(
            "Profiles.Proxy",
            tableName: TotusStrings.table,
            value: "Proxy",
            comment: "Settings > Profiles > profile editor: header of the proxy section.")
        static let usesProxy = NSLocalizedString(
            "Profiles.Proxy.Use",
            tableName: TotusStrings.table,
            value: "Use a Proxy",
            comment: "Settings > Profiles > profile editor: switch that turns the proxy on.")
        static let proxyType = NSLocalizedString(
            "Profiles.Proxy.Type",
            tableName: TotusStrings.table,
            value: "Type",
            comment: "Settings > Profiles > profile editor: label of the proxy type: HTTP, HTTPS or SOCKS5.")
        static let server = NSLocalizedString(
            "Profiles.Proxy.Server",
            tableName: TotusStrings.table,
            value: "Server",
            comment: "Settings > Profiles > profile editor: placeholder of the proxy's host name or address.")
        static let port = NSLocalizedString(
            "Profiles.Proxy.Port",
            tableName: TotusStrings.table,
            value: "Port",
            comment: "Settings > Profiles > profile editor: placeholder of the proxy's port.")
        static let username = NSLocalizedString(
            "Profiles.Proxy.Username",
            tableName: TotusStrings.table,
            value: "Username (Optional)",
            comment: "Settings > Profiles > profile editor: placeholder of the proxy's username.")
        static let password = NSLocalizedString(
            "Profiles.Proxy.Password",
            tableName: TotusStrings.table,
            value: "Password (Optional)",
            comment: "Settings > Profiles > profile editor: placeholder of the proxy's password.")
        static let proxyFooter = NSLocalizedString(
            "Profiles.Proxy.Footer",
            tableName: TotusStrings.table,
            value: "This profile’s pages, and requests the app makes for it, go through the proxy. When the proxy can’t be reached they fail; they never connect directly. The fraudulent website warning’s checks do not go through the proxy. WebRTC and WebTransport, which would connect directly and reveal your real IP address, are off in this profile’s pages while it uses a proxy, so video calls in web pages don’t work. The username and password stay in this device’s keychain and are never exported.",
            comment: "Settings > Profiles > profile editor: note under the proxy fields.")
        static let fraudWarning = NSLocalizedString(
            "Profiles.FraudWarning",
            tableName: TotusStrings.table,
            value: "Fraudulent Website Warning",
            comment: "Settings > Profiles > profile editor: switch that warns before opening a site listed as fraudulent.")
        static let fraudWarningFooter = NSLocalizedString(
            "Profiles.FraudWarning.Footer",
            tableName: TotusStrings.table,
            value: "Warns before opening a site that safe browsing lists as fraudulent or harmful. The check is made by the system’s safe browsing service, as in Safari, and its connections do not go through this profile’s proxy.",
            comment: "Settings > Profiles > profile editor: note under the fraudulent website warning switch.")
        static let webRTC = NSLocalizedString(
            "Profiles.WebRTC",
            tableName: TotusStrings.table,
            value: "WebRTC",
            comment: "Settings > Profiles > profile editor: switch for WebRTC, which web pages use for video calls.")
        static let webRTCOffWithProxy = NSLocalizedString(
            "Profiles.WebRTC.OffWithProxy",
            tableName: TotusStrings.table,
            value: "Always Off with a Proxy",
            comment: "Settings > Profiles > profile editor: shown in place of the WebRTC switch while the profile uses a proxy.")
        static let webRTCFooter = NSLocalizedString(
            "Profiles.WebRTC.Footer",
            tableName: TotusStrings.table,
            value: "Web pages use WebRTC for video calls and other real-time connections. It connects straight from this device, not through a proxy, so it is always off while the profile uses one, and this setting applies again once the proxy is removed.",
            comment: "Settings > Profiles > profile editor: note under the WebRTC switch.")
        static let fingerprint = NSLocalizedString(
            "Profiles.Fingerprint",
            tableName: TotusStrings.table,
            value: "Fingerprint",
            comment: "Settings > Profiles > profile editor: switch that changes some of the values web pages read about the device.")
        static let timeZone = NSLocalizedString(
            "Profiles.Fingerprint.TimeZone",
            tableName: TotusStrings.table,
            value: "Time Zone",
            comment: "Settings > Profiles > profile editor: row that opens the list of time zones the profile's web pages read.")
        static let deviceTimeZone = NSLocalizedString(
            "Profiles.Fingerprint.TimeZone.Device",
            tableName: TotusStrings.table,
            value: "This Device’s",
            comment: "Settings > Profiles > profile editor: time zone choice that keeps the device's own time zone.")
        static let location = NSLocalizedString(
            "Profiles.Fingerprint.Location",
            tableName: TotusStrings.table,
            value: "Location",
            comment: "Settings > Profiles > profile editor: picker for what web pages get when they ask for the device's location.")
        static let locationAsk = NSLocalizedString(
            "Profiles.Fingerprint.Location.Ask",
            tableName: TotusStrings.table,
            value: "Ask",
            comment: "Settings > Profiles > profile editor: location choice where the system asks, as in Safari.")
        static let locationDeny = NSLocalizedString(
            "Profiles.Fingerprint.Location.Deny",
            tableName: TotusStrings.table,
            value: "Always Deny",
            comment: "Settings > Profiles > profile editor: location choice that refuses every web page.")
        static let locationFixed = NSLocalizedString(
            "Profiles.Fingerprint.Location.Fixed",
            tableName: TotusStrings.table,
            value: "Fixed",
            comment: "Settings > Profiles > profile editor: location choice that gives web pages the latitude and longitude below.")
        static let latitude = NSLocalizedString(
            "Profiles.Fingerprint.Latitude",
            tableName: TotusStrings.table,
            value: "Latitude",
            comment: "Settings > Profiles > profile editor: field for the fixed location's latitude.")
        static let longitude = NSLocalizedString(
            "Profiles.Fingerprint.Longitude",
            tableName: TotusStrings.table,
            value: "Longitude",
            comment: "Settings > Profiles > profile editor: field for the fixed location's longitude.")
        static let invalidLocation = NSLocalizedString(
            "Profiles.Fingerprint.InvalidLocation",
            tableName: TotusStrings.table,
            value: "The latitude must be from −90 to 90 and the longitude from −180 to 180.",
            comment: "Settings > Profiles > profile editor: error under a fixed location that is out of range.")
        static let noise = NSLocalizedString(
            "Profiles.Fingerprint.Noise",
            tableName: TotusStrings.table,
            value: "Canvas, WebGL and Audio Noise",
            comment: "Settings > Profiles > profile editor: switch that adds noise to canvas, WebGL and audio data.")
        static let newNoise = NSLocalizedString(
            "Profiles.Fingerprint.NewNoise",
            tableName: TotusStrings.table,
            value: "New Noise",
            comment: "Settings > Profiles > profile editor: button that gives the profile other canvas, WebGL and audio noise.")
        static let fingerprintFooter = NSLocalizedString(
            "Profiles.Fingerprint.Footer",
            tableName: TotusStrings.table,
            value: "With the fingerprint on, this profile’s pages, their frames and workers read the time zone and location chosen here. WebKit sets the time zone, so the page, its frames and workers all read the same one, but sites can still compare it with where your IP address is. Noise changes canvas, WebGL and audio data in a way that stays the same for this profile, and sites can notice it: workers read the canvas without it, and the changed functions can be detected. The screen, User-Agent, language and graphics chip stay this device’s own. It is for privacy and compatibility testing and does not make the profile undetectable.",
            comment: "Settings > Profiles > profile editor: note under the fingerprint settings.")
        static let bookmarks = NSLocalizedString(
            "Profiles.Bookmarks",
            tableName: TotusStrings.table,
            value: "Bookmarks and Pinned Sites",
            comment: "Settings > Profiles > profile editor: picker that chooses whether the profile has its own bookmarks or uses the default profile's.")
        static let bookmarksSeparate = NSLocalizedString(
            "Profiles.Bookmarks.Separate",
            tableName: TotusStrings.table,
            value: "Separate",
            comment: "Settings > Profiles > profile editor: option of the bookmarks picker. The profile uses its own bookmarks, pinned sites and reading list.")
        static let bookmarksShared = NSLocalizedString(
            "Profiles.Bookmarks.Shared",
            tableName: TotusStrings.table,
            value: "Shared with Default Profile",
            comment: "Settings > Profiles > profile editor: option of the bookmarks picker. The profile uses the default profile's bookmarks, pinned sites and reading list.")
        static let bookmarksFooter = NSLocalizedString(
            "Profiles.Bookmarks.Footer",
            tableName: TotusStrings.table,
            value: "Separate: this profile has its own bookmarks, pinned sites and reading list, which start empty. Shared: it uses the default profile’s. Switching keeps both: this profile’s own come back when you switch back, and nothing is merged.",
            comment: "Settings > Profiles > profile editor: note under the bookmarks picker.")
        static let deleteLibraryMessage = NSLocalizedString(
            "Profiles.Delete.Library",
            tableName: TotusStrings.table,
            value: "Its own bookmarks (%1$d), pinned sites (%2$d) and reading list (%3$d) are deleted too.",
            comment: "Settings > Profiles: added to the message of the alert before a profile with bookmarks of its own is deleted. Takes the number of its bookmarks, pinned sites and reading list items.")
        static let librarySeparate = NSLocalizedString(
            "Profiles.Library.Separate",
            tableName: TotusStrings.table,
            value: "This profile’s own bookmarks",
            comment: "Bookmarks panel: shown above the bookmarks when the window's profile has its own bookmarks.")
        static let libraryShared = NSLocalizedString(
            "Profiles.Library.Shared",
            tableName: TotusStrings.table,
            value: "Bookmarks shared with the default profile",
            comment: "Bookmarks panel: shown above the bookmarks when the window's profile uses the default profile's bookmarks.")
        static let libraryDefault = NSLocalizedString(
            "Profiles.Library.Default",
            tableName: TotusStrings.table,
            value: "The default profile’s bookmarks",
            comment: "Bookmarks panel: shown above the bookmarks when the window uses the default profile and other profiles exist.")
        static let invalidName = NSLocalizedString(
            "Profiles.Problem.Name",
            tableName: TotusStrings.table,
            value: "Enter a name.",
            comment: "Settings > Profiles > profile editor: shown when a profile has no name.")
        static let invalidServer = NSLocalizedString(
            "Profiles.Problem.Server",
            tableName: TotusStrings.table,
            value: "Enter the proxy’s server and a port from 1 to 65535.",
            comment: "Settings > Profiles > profile editor: shown when the proxy's server or port is missing or wrong.")
        static let passwordWithoutUsername = NSLocalizedString(
            "Profiles.Problem.PasswordWithoutUsername",
            tableName: TotusStrings.table,
            value: "A password needs a username.",
            comment: "Settings > Profiles > profile editor: shown when a proxy password is entered without a username.")
        static let credentialTooLong = NSLocalizedString(
            "Profiles.Problem.CredentialTooLong",
            tableName: TotusStrings.table,
            value: "The username and the password can each have at most 255 bytes.",
            comment: "Settings > Profiles > profile editor: shown when the proxy's username or password is too long.")
        enum Colors {
            static let blue = NSLocalizedString(
                "Profiles.Color.Blue",
                tableName: TotusStrings.table,
                value: "Blue",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let green = NSLocalizedString(
                "Profiles.Color.Green",
                tableName: TotusStrings.table,
                value: "Green",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let orange = NSLocalizedString(
                "Profiles.Color.Orange",
                tableName: TotusStrings.table,
                value: "Orange",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let red = NSLocalizedString(
                "Profiles.Color.Red",
                tableName: TotusStrings.table,
                value: "Red",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let purple = NSLocalizedString(
                "Profiles.Color.Purple",
                tableName: TotusStrings.table,
                value: "Purple",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let pink = NSLocalizedString(
                "Profiles.Color.Pink",
                tableName: TotusStrings.table,
                value: "Pink",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let teal = NSLocalizedString(
                "Profiles.Color.Teal",
                tableName: TotusStrings.table,
                value: "Teal",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let yellow = NSLocalizedString(
                "Profiles.Color.Yellow",
                tableName: TotusStrings.table,
                value: "Yellow",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
            static let gray = NSLocalizedString(
                "Profiles.Color.Gray",
                tableName: TotusStrings.table,
                value: "Gray",
                comment: "Settings > Profiles > profile editor: name of a profile color, for VoiceOver.")
        }
        static let more = NSLocalizedString(
            "Profiles.More",
            tableName: TotusStrings.table,
            value: "More",
            comment: "Settings > Profiles: VoiceOver label of the button with the export and import actions.")
        enum Export {
            static let action = NSLocalizedString(
                "Profiles.Export.Action",
                tableName: TotusStrings.table,
                value: "Export…",
                comment: "Settings > Profiles: menu action that starts an export of profiles.")
            static let title = NSLocalizedString(
                "Profiles.Export.Title",
                tableName: TotusStrings.table,
                value: "Export Profiles",
                comment: "Settings > Profiles > export: title of the export sheet.")
            static let button = NSLocalizedString(
                "Profiles.Export.Button",
                tableName: TotusStrings.table,
                value: "Export",
                comment: "Settings > Profiles > export: button that writes the export file.")
            static let profiles = NSLocalizedString(
                "Profiles.Export.Profiles",
                tableName: TotusStrings.table,
                value: "Profiles to Export",
                comment: "Settings > Profiles > export: header of the list of profiles to export.")
            static let footer = NSLocalizedString(
                "Profiles.Export.Footer",
                tableName: TotusStrings.table,
                value: "The file has each profile’s name, color, note and proxy server. Proxy usernames and passwords are never exported.",
                comment: "Settings > Profiles > export: note under the list of profiles to export.")
            static let cookies = NSLocalizedString(
                "Profiles.Export.Cookies",
                tableName: TotusStrings.table,
                value: "Include Cookies",
                comment: "Settings > Profiles > export: switch that adds each profile's cookies to the export.")
            static let cookiesFooter = NSLocalizedString(
                "Profiles.Export.Cookies.Footer",
                tableName: TotusStrings.table,
                value: "Cookies keep you signed in to websites, so anyone with the file may get into your accounts. Only move it between devices you trust, and delete it afterwards.",
                comment: "Settings > Profiles > export: warning under the switch that adds cookies to the export.")
            static let failed = NSLocalizedString(
                "Profiles.Export.Failed",
                tableName: TotusStrings.table,
                value: "The profiles could not be exported.",
                comment: "Settings > Profiles > export: error when the export file cannot be written.")
        }
        enum Import {
            static let action = NSLocalizedString(
                "Profiles.Import.Action",
                tableName: TotusStrings.table,
                value: "Import…",
                comment: "Settings > Profiles: menu action that adds the profiles of an export file.")
            static let doneTitle = NSLocalizedString(
                "Profiles.Import.Done",
                tableName: TotusStrings.table,
                value: "Profiles Imported",
                comment: "Settings > Profiles > import: title of the alert after an import.")
            static let count = NSLocalizedString(
                "Profiles.Import.Count",
                tableName: TotusStrings.table,
                value: "Profiles added: %d.",
                comment: "Settings > Profiles > import: how many profiles an import added. Takes the number.")
            static let credentials = NSLocalizedString(
                "Profiles.Import.Credentials",
                tableName: TotusStrings.table,
                value: "Enter the proxy username and password again for %d of them.",
                comment: "Settings > Profiles > import: how many imported profiles need their proxy username and password again. Takes the number.")
            static let notAProfileFile = NSLocalizedString(
                "Profiles.Import.NotAProfileFile",
                tableName: TotusStrings.table,
                value: "This file is not a profile export.",
                comment: "Settings > Profiles > import: error when the chosen file is not a profile export.")
            static let newerVersion = NSLocalizedString(
                "Profiles.Import.NewerVersion",
                tableName: TotusStrings.table,
                value: "This file comes from a newer version of the app. Update the app to import it.",
                comment: "Settings > Profiles > import: error when the export file is from a newer app version.")
            static let failed = NSLocalizedString(
                "Profiles.Import.Failed",
                tableName: TotusStrings.table,
                value: "The profiles could not be imported.",
                comment: "Settings > Profiles > import: error when the profiles of an export file cannot be added.")
        }
    }

    enum DataManagement {
        static let scope = NSLocalizedString(
            "DataManagement.Scope",
            tableName: TotusStrings.table,
            value: "Clear data of: %@",
            comment: "Settings > Data Management: the button at the top that chooses whose data is cleared. Takes a profile name or “All profiles”.")
        static let allProfiles = NSLocalizedString(
            "DataManagement.AllProfiles",
            tableName: TotusStrings.table,
            value: "All profiles",
            comment: "Settings > Data Management: the choice that clears the data of every profile.")
        static let sharedNote = NSLocalizedString(
            "DataManagement.Scope.Note",
            tableName: TotusStrings.table,
            value: "Downloaded files and tracking protection exceptions are shared by all profiles, so they appear only when you choose All profiles.",
            comment: "Settings > Data Management: note under the button that chooses whose data is cleared.")
        static let confirmProfiles = NSLocalizedString(
            "DataManagement.Confirm.Profiles",
            tableName: TotusStrings.table,
            value: "Profiles to clear: %@",
            comment: "Settings > Data Management: line of the confirmation before clearing. Takes the names of the profiles.")
        static let websiteDataProfile = NSLocalizedString(
            "DataManagement.WebsiteData.Profile",
            tableName: TotusStrings.table,
            value: "Profile: %@",
            comment: "Settings > Data Management > Website Data: the button at the top that chooses whose website data is listed. Takes the profile name.")
    }

    /// What the app says while the profile list cannot be read.
    enum SelfCheck {
        static let title = NSLocalizedString(
            "SelfCheck.Title",
            tableName: TotusStrings.table,
            value: "Privacy Self-Check",
            comment: "Privacy self-check page: title.")
        static let intro = NSLocalizedString(
            "SelfCheck.Intro",
            tableName: TotusStrings.table,
            value: "This page checks what web pages can use in this tab’s profile. The checks run on this device and connect to no site.",
            comment: "Privacy self-check page: what the page does.")
        static let webRTCHeading = NSLocalizedString(
            "SelfCheck.WebRTC.Heading",
            tableName: TotusStrings.table,
            value: "Connections around the proxy",
            comment: "Privacy self-check page: heading of the WebRTC and WebTransport section.")
        static let checking = NSLocalizedString(
            "SelfCheck.Checking",
            tableName: TotusStrings.table,
            value: "Checking…",
            comment: "Privacy self-check page: shown while a check runs.")
        static let page = NSLocalizedString(
            "SelfCheck.Page",
            tableName: TotusStrings.table,
            value: "Page",
            comment: "Privacy self-check page: row for the page itself.")
        static let blankFrame = NSLocalizedString(
            "SelfCheck.BlankFrame",
            tableName: TotusStrings.table,
            value: "Blank frame",
            comment: "Privacy self-check page: row for an empty iframe the page adds.")
        static let sourceFrame = NSLocalizedString(
            "SelfCheck.SourceFrame",
            tableName: TotusStrings.table,
            value: "srcdoc frame",
            comment: "Privacy self-check page: row for an iframe whose content is given in its srcdoc attribute.")
        static let markupFrame = NSLocalizedString(
            "SelfCheck.MarkupFrame",
            tableName: TotusStrings.table,
            value: "Frame written as HTML",
            comment: "Privacy self-check page: row for an iframe the page writes with innerHTML.")
        static let nestedFrame = NSLocalizedString(
            "SelfCheck.NestedFrame",
            tableName: TotusStrings.table,
            value: "Frame inside a frame",
            comment: "Privacy self-check page: row for an iframe inside another iframe.")
        static let worker = NSLocalizedString(
            "SelfCheck.Worker",
            tableName: TotusStrings.table,
            value: "Worker",
            comment: "Privacy self-check page: row for a web worker the page starts.")
        static let available = NSLocalizedString(
            "SelfCheck.Available",
            tableName: TotusStrings.table,
            value: "Available",
            comment: "Privacy self-check page: a feature is available there.")
        static let off = NSLocalizedString(
            "SelfCheck.Off",
            tableName: TotusStrings.table,
            value: "Off",
            comment: "Privacy self-check page: a feature is off there.")
        static let unknown = NSLocalizedString(
            "SelfCheck.Unknown",
            tableName: TotusStrings.table,
            value: "Couldn’t check",
            comment: "Privacy self-check page: the check gave no answer.")
        static let allOff = NSLocalizedString(
            "SelfCheck.AllOff",
            tableName: TotusStrings.table,
            value: "WebRTC and WebTransport are off everywhere in this profile’s pages, so they can’t connect around its proxy.",
            comment: "Privacy self-check page: verdict when WebRTC and WebTransport are off in every frame and worker.")
        static let someOn = NSLocalizedString(
            "SelfCheck.SomeOn",
            tableName: TotusStrings.table,
            value: "%@ can be used in this profile’s pages. These connections don’t go through a proxy, so this is only expected in a profile without one.",
            comment: "Privacy self-check page: verdict when WebRTC or WebTransport is available. %@ names them.")
        static let mixed = NSLocalizedString(
            "SelfCheck.Mixed",
            tableName: TotusStrings.table,
            value: "Warning: the frames and the worker gave different answers. Please report this.",
            comment: "Privacy self-check page: verdict when frames disagree.")
        static let candidates = NSLocalizedString(
            "SelfCheck.Candidates",
            tableName: TotusStrings.table,
            value: "Local connection candidates: %d (gathered without any server, so nothing was sent).",
            comment: "Privacy self-check page: number of WebRTC candidates gathered without a STUN server. %d is the number.")
        static let valuesHeading = NSLocalizedString(
            "SelfCheck.Values.Heading",
            tableName: TotusStrings.table,
            value: "What pages and workers read",
            comment: "Privacy self-check page: heading of the table that compares what the page and a worker read.")
        static let valuesNote = NSLocalizedString(
            "SelfCheck.Values.Note",
            tableName: TotusStrings.table,
            value: "Fingerprinting scripts compare these values between a page and a worker. A profile’s fingerprint only changes what both read alike: its time zone. Its canvas noise reaches pages and their frames but not workers, which read the real canvas, so that row differs while the profile adds noise. Everything else stays this device’s own.",
            comment: "Privacy self-check page: note above the table that compares what the page and a worker read.")
        static let valuesLimits = NSLocalizedString(
            "SelfCheck.Values.Limits",
            tableName: TotusStrings.table,
            value: "Sites can also tell devices and browsers apart by what Totus cannot change: the TLS and HTTP/2 handshakes, the IP address and DNS come from the system and the network, and pages have no Service Worker (navigator.serviceWorker), which sites can easily notice.",
            comment: "Privacy self-check page: note under the table that compares what the page and a worker read, on what Totus cannot change.")
        static let timeZone = NSLocalizedString(
            "SelfCheck.Values.TimeZone",
            tableName: TotusStrings.table,
            value: "Time zone",
            comment: "Privacy self-check page: row of the time zone in the page and worker table.")
        static let language = NSLocalizedString(
            "SelfCheck.Values.Language",
            tableName: TotusStrings.table,
            value: "Languages",
            comment: "Privacy self-check page: row of the preferred languages in the page and worker table.")
        static let cores = NSLocalizedString(
            "SelfCheck.Values.Cores",
            tableName: TotusStrings.table,
            value: "Processor cores",
            comment: "Privacy self-check page: row of the number of processor cores in the page and worker table.")
        static let userAgent = NSLocalizedString(
            "SelfCheck.Values.UserAgent",
            tableName: TotusStrings.table,
            value: "User agent",
            comment: "Privacy self-check page: row of the browser's User-Agent text in the page and worker table.")
        static let canvas = NSLocalizedString(
            "SelfCheck.Values.Canvas",
            tableName: TotusStrings.table,
            value: "Canvas",
            comment: "Privacy self-check page: row of a drawing's fingerprint in the page and worker table.")
        static let webGL = NSLocalizedString(
            "SelfCheck.Values.WebGL",
            tableName: TotusStrings.table,
            value: "WebGL graphics",
            comment: "Privacy self-check page: row of the WebGL graphics vendor and renderer in the page and worker table.")
        static let same = NSLocalizedString(
            "SelfCheck.Values.Same",
            tableName: TotusStrings.table,
            value: "Same",
            comment: "Privacy self-check page: the page and the worker read the same value.")
        static let differs = NSLocalizedString(
            "SelfCheck.Values.Differs",
            tableName: TotusStrings.table,
            value: "Differs",
            comment: "Privacy self-check page: the page and the worker read different values.")
        static let linksHeading = NSLocalizedString(
            "SelfCheck.Links.Heading",
            tableName: TotusStrings.table,
            value: "Check on a website",
            comment: "Privacy self-check page: heading of the links to outside test sites.")
        static let linksNote = NSLocalizedString(
            "SelfCheck.Links.Note",
            tableName: TotusStrings.table,
            value: "These sites are run by others. Opening one connects to it from this tab’s profile.",
            comment: "Privacy self-check page: note above the links to outside test sites.")
    }

    enum ProfileList {
        static let title = NSLocalizedString(
            "ProfileList.Title",
            tableName: TotusStrings.table,
            value: "Profiles Can’t Be Read",
            comment: "Alert shown while the profile list cannot be read: title.")
        static let newerVersion = NSLocalizedString(
            "ProfileList.NewerVersion",
            tableName: TotusStrings.table,
            value: "The profile list comes from a newer version of Totus. Please install the new version. Until then, pages don’t load, so that none connects without its profile’s proxy.",
            comment: "Alert shown while the profile list cannot be read: message when a newer version of the app wrote the list.")
        static let damaged = NSLocalizedString(
            "ProfileList.Damaged",
            tableName: TotusStrings.table,
            value: "The profile list can’t be read. To keep pages from connecting without their proxy, all pages have stopped loading. You can try again or reset the profiles.",
            comment: "Alert shown while the profile list cannot be read: message when the list is damaged.")
        static let retry = NSLocalizedString(
            "ProfileList.Retry",
            tableName: TotusStrings.table,
            value: "Try Again",
            comment: "Alert shown while the profile list cannot be read: button that reads the list again.")
        static let reset = NSLocalizedString(
            "ProfileList.Reset",
            tableName: TotusStrings.table,
            value: "Reset Profiles…",
            comment: "Alert shown while the profile list cannot be read: button that asks before resetting the profiles.")
        static let resetTitle = NSLocalizedString(
            "ProfileList.Reset.Title",
            tableName: TotusStrings.table,
            value: "Reset Profiles?",
            comment: "Confirmation before the profiles are reset because their list cannot be read: title.")
        static let resetMessage = NSLocalizedString(
            "ProfileList.Reset.Message",
            tableName: TotusStrings.table,
            value: "Only the default profile will remain. It uses no proxy, so pages will connect directly. All other profiles are deleted with their data: cookies, history, bookmarks and proxy passwords. The unreadable list is kept in a separate file for troubleshooting.",
            comment: "Confirmation before the profiles are reset because their list cannot be read: message.")
        static let resetConfirm = NSLocalizedString(
            "ProfileList.Reset.Confirm",
            tableName: TotusStrings.table,
            value: "Reset",
            comment: "Confirmation before the profiles are reset: the button that resets them.")
        static let resetFailed = NSLocalizedString(
            "ProfileList.Reset.Failed",
            tableName: TotusStrings.table,
            value: "The profiles could not be reset.",
            comment: "Alert when resetting the profiles failed.")
        static let pageTitle = NSLocalizedString(
            "ProfileList.Page.Title",
            tableName: TotusStrings.table,
            value: "Pages Are Paused",
            comment: "Page shown instead of a web page while the profile list cannot be read: title.")
        static let pageWaiting = NSLocalizedString(
            "ProfileList.Page.Waiting",
            tableName: TotusStrings.table,
            value: "Totus can read its profiles once this device has been unlocked. Pages load again then.",
            comment: "Page shown instead of a web page before the device's first unlock, while the profile list cannot be read yet.")
        static let pageDamaged = NSLocalizedString(
            "ProfileList.Page.Damaged",
            tableName: TotusStrings.table,
            value: "The profile list can’t be read. To keep pages from connecting without their proxy, all pages have stopped loading. Try again or reset the profiles in the message Totus shows.",
            comment: "Page shown instead of a web page while the profile list is damaged.")
    }

    enum Calendar {
        static let title = NSLocalizedString(
            "Calendar.Events.Title",
            tableName: TotusStrings.table,
            value: "Add to Calendar",
            comment: "Calendar file events list: title.")
        /// Takes the site and the number of events.
        static let message = NSLocalizedString(
            "Calendar.Events.Message",
            tableName: TotusStrings.table,
            value: "%1$@ offers %2$ld events. Choose the ones to add; each opens in the calendar editor before it is saved.",
            comment: "Calendar file events list: note above the events. %1$@ is the site, %2$ld the number of events.")
        static let next = NSLocalizedString(
            "Calendar.Events.Next",
            tableName: TotusStrings.table,
            value: "Next",
            comment: "Calendar file events list: button that opens the chosen events in the calendar editor, one after another.")
        static let cancel = NSLocalizedString(
            "Calendar.Events.Cancel",
            tableName: TotusStrings.table,
            value: "Cancel",
            comment: "Calendar file events list: button that closes the list without adding anything.")
        static let allDay = NSLocalizedString(
            "Calendar.Events.AllDay",
            tableName: TotusStrings.table,
            value: "All day",
            comment: "Calendar file events list: shown after the date of an all-day event.")
        static let untitled = NSLocalizedString(
            "Calendar.Events.Untitled",
            tableName: TotusStrings.table,
            value: "Untitled Event",
            comment: "Calendar file events list: title of an event that has none.")
        static let repeatNotAdded = NSLocalizedString(
            "Calendar.Events.RepeatNotAdded",
            tableName: TotusStrings.table,
            value: "This event repeats, but its repeat rule can’t be added. It is added once.",
            comment: "Calendar file events list: note under an event whose repeat rule the calendar can't take.")
        static let unreadableTitle = NSLocalizedString(
            "Calendar.Unreadable.Title",
            tableName: TotusStrings.table,
            value: "Can’t Read the Calendar File",
            comment: "Alert when a calendar file has no event the app can add: title.")
        static let unreadableMessage = NSLocalizedString(
            "Calendar.Unreadable.Message",
            tableName: TotusStrings.table,
            value: "Totus found no event it can add in this file. You can save the file to Files and open it with another app.",
            comment: "Alert when a calendar file has no event the app can add: message.")
        static let saveToFiles = NSLocalizedString(
            "Calendar.SaveToFiles",
            tableName: TotusStrings.table,
            value: "Save to Files",
            comment: "Alert when a calendar file can't be read: button that saves the file in the Files app.")
        static let downloadFailedTitle = NSLocalizedString(
            "Calendar.DownloadFailed.Title",
            tableName: TotusStrings.table,
            value: "Can’t Download the Calendar File",
            comment: "Alert when a calendar file can't be downloaded: title.")
        static let downloadFailedMessage = NSLocalizedString(
            "Calendar.DownloadFailed.Message",
            tableName: TotusStrings.table,
            value: "The file couldn’t be downloaded through this tab’s profile. Check its proxy and try again.",
            comment: "Alert when a calendar file can't be downloaded: message.")
        static let ok = NSLocalizedString(
            "Calendar.OK",
            tableName: TotusStrings.table,
            value: "OK",
            comment: "Alerts about calendar files: button that closes the alert.")
    }

    enum Media {
        static let title = NSLocalizedString(
            "Media.List.Title",
            tableName: TotusStrings.table,
            value: "Videos",
            comment: "Video list: title.")
        static let done = NSLocalizedString(
            "Media.List.Done",
            tableName: TotusStrings.table,
            value: "Done",
            comment: "Video list: button that closes the list.")
        static let protected = NSLocalizedString(
            "Media.List.Protected",
            tableName: TotusStrings.table,
            value: "Protected content, downloading is not supported",
            comment: "Video list: shown instead of the videos when the page uses DRM.")
        static let protectedDetail = NSLocalizedString(
            "Media.List.Protected.Detail",
            tableName: TotusStrings.table,
            value: "This page uses DRM. Totus doesn’t read or download its videos.",
            comment: "Video list: explanation under the protected content notice.")
        static let empty = NSLocalizedString(
            "Media.List.Empty",
            tableName: TotusStrings.table,
            value: "No videos found on this page yet. Start playing one, then look again.",
            comment: "Video list: shown when the page has no videos yet.")
        static let hls = NSLocalizedString(
            "Media.List.Kind.HLS",
            tableName: TotusStrings.table,
            value: "HLS stream",
            comment: "Video list: kind of a video that is an HLS playlist.")
        static let dash = NSLocalizedString(
            "Media.List.Kind.DASH",
            tableName: TotusStrings.table,
            value: "DASH stream",
            comment: "Video list: kind of a video that is a DASH manifest.")
        static let file = NSLocalizedString(
            "Media.List.Kind.File",
            tableName: TotusStrings.table,
            value: "Video file",
            comment: "Video list: kind of a video that is one whole file.")
        static let embedded = NSLocalizedString(
            "Media.List.Embedded",
            tableName: TotusStrings.table,
            value: "In an embedded frame",
            comment: "Video list: shown for a video found in a frame inside the page.")
        static let read = NSLocalizedString(
            "Media.List.Read",
            tableName: TotusStrings.table,
            value: "Read Versions",
            comment: "Video list: button that reads a stream's playlist to show its versions.")
        static let download = NSLocalizedString(
            "Media.List.Download",
            tableName: TotusStrings.table,
            value: "Download",
            comment: "Video list: button that downloads a video file.")
        static let copyLink = NSLocalizedString(
            "Media.List.CopyLink",
            tableName: TotusStrings.table,
            value: "Copy Link",
            comment: "Video list: action that copies the address of a video.")
        static let live = NSLocalizedString(
            "Media.List.Live",
            tableName: TotusStrings.table,
            value: "Live stream, downloading is not supported",
            comment: "Video list: shown for a stream that is live.")
        static let unreadable = NSLocalizedString(
            "Media.List.Unreadable",
            tableName: TotusStrings.table,
            value: "Couldn’t read this playlist",
            comment: "Video list: shown when a stream's playlist couldn't be read or isn't supported.")
        static let separateAudio = NSLocalizedString(
            "Media.List.SeparateAudio",
            tableName: TotusStrings.table,
            value: "Picture and sound come separately",
            comment: "Video list: shown for a stream whose audio is a separate playlist.")
        static let footer = NSLocalizedString(
            "Media.List.Footer",
            tableName: TotusStrings.table,
            value: "Nothing is requested until you tap Read Versions or Download. Requests go through this tab’s profile: its proxy, cookies and User-Agent.",
            comment: "Video list: note at the bottom of the list.")
        static let accessibilityCount = NSLocalizedString(
            "Media.Button.Accessibility",
            tableName: TotusStrings.table,
            value: "Videos on this page: %ld",
            comment: "Accessibility label of the button that opens the video list. %ld is the number of videos.")
        static let accessibilityProtected = NSLocalizedString(
            "Media.Button.Accessibility.Protected",
            tableName: TotusStrings.table,
            value: "This page’s videos are protected",
            comment: "Accessibility label of the button that opens the video list when the page uses DRM.")
        static let streamNote = NSLocalizedString(
            "Media.List.StreamNote",
            tableName: TotusStrings.table,
            value: "Tap a version to download it. Its segments are joined into one file in Downloads. Downloading runs only while Totus is open.",
            comment: "Video list: note under a stream's versions, each of which is a download button.")
        static let added = NSLocalizedString(
            "Media.Added",
            tableName: TotusStrings.table,
            value: "Added to video downloads",
            comment: "Toast after a stream was added to the video downloads.")
        static let addedShow = NSLocalizedString(
            "Media.Added.Show",
            tableName: TotusStrings.table,
            value: "Show",
            comment: "Button on the toast after a stream was added to the video downloads; it opens Downloads.")
        static let noticeTitle = NSLocalizedString(
            "Media.Notice.Title",
            tableName: TotusStrings.table,
            value: "Before You Download Videos",
            comment: "Title of the reminder shown before the first video download.")
        static let noticeMessage = NSLocalizedString(
            "Media.Notice.Message",
            tableName: TotusStrings.table,
            value: "Only download videos you have the right to keep. Many sites’ terms and copyright law don’t allow it, so check first. Protected (DRM) videos are never downloaded. Downloads go through this tab’s profile: its proxy, cookies and User-Agent.",
            comment: "Text of the reminder shown before the first video download.")
        static let noticeContinue = NSLocalizedString(
            "Media.Notice.Continue",
            tableName: TotusStrings.table,
            value: "Continue",
            comment: "Button of the reminder before the first video download that goes on with the download.")
        static let noticeCancel = NSLocalizedString(
            "Media.Notice.Cancel",
            tableName: TotusStrings.table,
            value: "Cancel",
            comment: "Button of the reminder before the first video download that doesn't download.")
        static let tasksTitle = NSLocalizedString(
            "Media.Tasks.Title",
            tableName: TotusStrings.table,
            value: "Video Downloads",
            comment: "Downloads panel: heading of the video download tasks.")
        static let tasksFooter = NSLocalizedString(
            "Media.Tasks.Footer",
            tableName: TotusStrings.table,
            value: "Videos download only while Totus is open, and carry on from where they stopped. Tasks from private tabs are deleted when private browsing ends.",
            comment: "Downloads panel: note under the video download tasks.")
        static let taskWaiting = NSLocalizedString(
            "Media.Task.Waiting",
            tableName: TotusStrings.table,
            value: "Waiting",
            comment: "Downloads panel: a video download that waits for another one to finish, or for the app to be open.")
        static let taskStarting = NSLocalizedString(
            "Media.Task.Starting",
            tableName: TotusStrings.table,
            value: "Starting",
            comment: "Downloads panel: a video download that is reading its playlist.")
        static let taskDownloading = NSLocalizedString(
            "Media.Task.Downloading",
            tableName: TotusStrings.table,
            value: "Downloading · %ld of %ld segments",
            comment: "Downloads panel: a video download in progress. The first %ld is the segments downloaded, the second all segments.")
        static let taskPaused = NSLocalizedString(
            "Media.Task.Paused",
            tableName: TotusStrings.table,
            value: "Paused",
            comment: "Downloads panel: a paused video download.")
        static let taskPausedAt = NSLocalizedString(
            "Media.Task.PausedAt",
            tableName: TotusStrings.table,
            value: "Paused · %ld of %ld segments",
            comment: "Downloads panel: a paused video download. The first %ld is the segments downloaded, the second all segments.")
        static let taskJoining = NSLocalizedString(
            "Media.Task.Joining",
            tableName: TotusStrings.table,
            value: "Joining into one file",
            comment: "Downloads panel: a video download whose segments are being joined.")
        static let taskFailed = NSLocalizedString(
            "Media.Task.Failed",
            tableName: TotusStrings.table,
            value: "Failed: %@",
            comment: "Downloads panel: a video download that failed. %@ says why.")
        static let taskPrivate = NSLocalizedString(
            "Media.Task.Private",
            tableName: TotusStrings.table,
            value: "Private",
            comment: "Downloads panel: added to the status of a video download from a private tab.")
        static let taskPause = NSLocalizedString(
            "Media.Task.Pause",
            tableName: TotusStrings.table,
            value: "Pause",
            comment: "Downloads panel: button that pauses a video download.")
        static let taskResume = NSLocalizedString(
            "Media.Task.Resume",
            tableName: TotusStrings.table,
            value: "Resume",
            comment: "Downloads panel: button that resumes a paused video download.")
        static let taskRetry = NSLocalizedString(
            "Media.Task.Retry",
            tableName: TotusStrings.table,
            value: "Retry",
            comment: "Downloads panel: button that tries a failed video download again.")
        static let taskDelete = NSLocalizedString(
            "Media.Task.Delete",
            tableName: TotusStrings.table,
            value: "Delete",
            comment: "Downloads panel: action that deletes a video download and what it downloaded.")
        static let taskMore = NSLocalizedString(
            "Media.Task.More",
            tableName: TotusStrings.table,
            value: "More",
            comment: "Downloads panel: accessibility label of the menu of a video download.")
        static let failedProfileGone = NSLocalizedString(
            "Media.Failed.ProfileGone",
            tableName: TotusStrings.table,
            value: "Its profile was deleted",
            comment: "Downloads panel: why a video download failed.")
        static let failedSegment = NSLocalizedString(
            "Media.Failed.Segment",
            tableName: TotusStrings.table,
            value: "Segment %ld couldn’t be downloaded (%@)",
            comment: "Downloads panel: why a video download failed. %ld is the segment's number, %@ the reason.")
        static let failedStatus = NSLocalizedString(
            "Media.Failed.Status",
            tableName: TotusStrings.table,
            value: "The server answered %ld",
            comment: "Downloads panel: why a video download failed. %ld is the HTTP status code.")
        static let failedCannotCombine = NSLocalizedString(
            "Media.Failed.CannotCombine",
            tableName: TotusStrings.table,
            value: "Its picture and sound can’t be put together in one file",
            comment: "Downloads panel: why a video download failed.")
        static let failedUnsupported = NSLocalizedString(
            "Media.Failed.Unsupported",
            tableName: TotusStrings.table,
            value: "Not supported (%@)",
            comment: "Downloads panel: why a video download failed. %@ is a technical detail.")
        static let playerShare = NSLocalizedString(
            "Media.Player.Share",
            tableName: TotusStrings.table,
            value: "Share",
            comment: "Video player: action that shares the video.")
        static let playerSaveToPhotos = NSLocalizedString(
            "Media.Player.SaveToPhotos",
            tableName: TotusStrings.table,
            value: "Save to Photos",
            comment: "Video player: action that saves the video to the photo library.")
        static let playerSaveToFiles = NSLocalizedString(
            "Media.Player.SaveToFiles",
            tableName: TotusStrings.table,
            value: "Save to Files",
            comment: "Video player: action that saves a copy of the video with the Files app.")
        static let playerSavedToPhotos = NSLocalizedString(
            "Media.Player.Saved",
            tableName: TotusStrings.table,
            value: "Saved to Photos",
            comment: "Video player: shown once the video was saved to the photo library.")
        static let playerSaveToPhotosFailed = NSLocalizedString(
            "Media.Player.SaveFailed",
            tableName: TotusStrings.table,
            value: "Couldn’t save to Photos. Check in Settings that Totus may add photos.",
            comment: "Video player: shown when the video couldn't be saved to the photo library.")
        static let playerActions = NSLocalizedString(
            "Media.Player.Actions",
            tableName: TotusStrings.table,
            value: "Actions",
            comment: "Video player: accessibility label of the menu with share and save actions.")
    }

    enum Extensions {
        static let blockingWebRequest = NSLocalizedString(
            "Extensions.Compat.BlockingWebRequest",
            tableName: TotusStrings.table,
            value: "It can’t block or change requests with webRequest. Ad blockers that depend on it won’t work; ones built on declarativeNetRequest do.",
            comment: "Extension install confirmation: note when the extension asks for blocking webRequest, which WebKit doesn't have.")
        static let unsupportedPermissions = NSLocalizedString(
            "Extensions.Compat.UnsupportedPermissions",
            tableName: TotusStrings.table,
            value: "These permissions aren’t supported, so what needs them won’t work: %@",
            comment: "Extension install confirmation: note listing the permissions WebKit doesn't support. %@ is the list.")
        static let listSeparator = NSLocalizedString(
            "Extensions.Compat.ListSeparator",
            tableName: TotusStrings.table,
            value: ", ",
            comment: "Extension install confirmation: separator between permission names in a list.")
        static let backgroundAsPage = NSLocalizedString(
            "Extensions.Compat.BackgroundAsPage",
            tableName: TotusStrings.table,
            value: "Its background runs as a background page instead of a service worker. Most extensions work the same; some may not.",
            comment: "Extension install confirmation: note when the extension's service worker background is run as a background page.")
        static let backgroundStopsWhenIdle = NSLocalizedString(
            "Extensions.Compat.BackgroundStopsWhenIdle",
            tableName: TotusStrings.table,
            value: "Its background was made to keep running; on iOS it stops when idle and starts again when needed. Most extensions work the same; ones that keep data only in memory may lose it.",
            comment: "Extension install confirmation: note when the extension's background was made to keep running, and on iOS stops when idle.")
        static let backgroundCannotRun = NSLocalizedString(
            "Extensions.Compat.BackgroundCannotRun",
            tableName: TotusStrings.table,
            value: "Its background can’t run in Totus, so it can’t be installed.",
            comment: "Extension install confirmation: note when the extension's background can't be made to run.")
        static let addToTotus = NSLocalizedString(
            "Extensions.PageButton.Add",
            tableName: TotusStrings.table,
            value: "Add to Totus",
            comment: "Floating button on an extension's store page: adds the extension to Totus.")
        static let installTitle = NSLocalizedString(
            "Extensions.Install.Title",
            tableName: TotusStrings.table,
            value: "Add Extension",
            comment: "Extension install sheet: title.")
        static let downloading = NSLocalizedString(
            "Extensions.Install.Downloading",
            tableName: TotusStrings.table,
            value: "Downloading…",
            comment: "Extension install sheet: shown while the package downloads.")
        static let checking = NSLocalizedString(
            "Extensions.Install.Checking",
            tableName: TotusStrings.table,
            value: "Checking…",
            comment: "Extension install sheet: shown while the package is unpacked and checked.")
        static let installing = NSLocalizedString(
            "Extensions.Install.Installing",
            tableName: TotusStrings.table,
            value: "Adding…",
            comment: "Extension install sheet: shown while the extension is added.")
        static let version = NSLocalizedString(
            "Extensions.Install.Version",
            tableName: TotusStrings.table,
            value: "Version %@",
            comment: "Extension install sheet: the extension's version. %@ is the version.")
        static let notesHeader = NSLocalizedString(
            "Extensions.Install.Notes",
            tableName: TotusStrings.table,
            value: "Before You Add It",
            comment: "Extension install sheet: header of what won't work in Totus.")
        static let permissionsHeader = NSLocalizedString(
            "Extensions.Install.Permissions",
            tableName: TotusStrings.table,
            value: "Permissions",
            comment: "Extension install sheet: header of the permissions it gets.")
        static let sitesHeader = NSLocalizedString(
            "Extensions.Install.Sites",
            tableName: TotusStrings.table,
            value: "Sites It Can Read and Change",
            comment: "Extension install sheet: header of the sites it gets access to.")
        static let allSites = NSLocalizedString(
            "Extensions.Install.AllSites",
            tableName: TotusStrings.table,
            value: "All sites",
            comment: "Extension install sheet: shown for access to every site.")
        static let profilesHeader = NSLocalizedString(
            "Extensions.Install.Profiles",
            tableName: TotusStrings.table,
            value: "Run in Profiles",
            comment: "Extension install sheet: header of the profiles to run it in.")
        static let profilesFooter = NSLocalizedString(
            "Extensions.Install.Profiles.Footer",
            tableName: TotusStrings.table,
            value: "What it stores is kept apart in each profile, and its own pages use the profile’s proxy. Open pages of these profiles load again.",
            comment: "Extension install sheet: footer under the profiles.")
        static let privateTabs = NSLocalizedString(
            "Extensions.Install.PrivateTabs",
            tableName: TotusStrings.table,
            value: "Run in Private Tabs",
            comment: "Extension install sheet: switch that runs it in private tabs too.")
        static let add = NSLocalizedString(
            "Extensions.Install.Add",
            tableName: TotusStrings.table,
            value: "Add",
            comment: "Extension install sheet: button that adds the extension.")
        static let cancel = NSLocalizedString(
            "Extensions.Install.Cancel",
            tableName: TotusStrings.table,
            value: "Cancel",
            comment: "Extension install sheet: button that closes the sheet without adding.")
        static let done = NSLocalizedString(
            "Extensions.Install.Done",
            tableName: TotusStrings.table,
            value: "Done",
            comment: "Extension install sheet: button that closes the sheet after adding.")
        static let added = NSLocalizedString(
            "Extensions.Install.Added",
            tableName: TotusStrings.table,
            value: "“%@” was added.",
            comment: "Extension install sheet: shown once the extension is added. %@ is its name.")
        static let downloadFailed = NSLocalizedString(
            "Extensions.Install.Error.Download",
            tableName: TotusStrings.table,
            value: "Couldn’t download the extension.",
            comment: "Extension install sheet: the package couldn't be downloaded.")
        static let tooLarge = NSLocalizedString(
            "Extensions.Install.Error.TooLarge",
            tableName: TotusStrings.table,
            value: "The extension is too large.",
            comment: "Extension install sheet: the package is over the size limit.")
        static let checksumMismatch = NSLocalizedString(
            "Extensions.Install.Error.Checksum",
            tableName: TotusStrings.table,
            value: "The download doesn’t match the checksum the store gave, so it wasn’t added.",
            comment: "Extension install sheet: the package doesn't match its SHA-256.")
        static let nothingOffered = NSLocalizedString(
            "Extensions.Install.Error.NothingOffered",
            tableName: TotusStrings.table,
            value: "The store didn’t offer a version of this extension to download. Try again later, or install it from a file.",
            comment: "Extension install sheet: the store answered without a package to download.")
        static let unreadable = NSLocalizedString(
            "Extensions.Install.Error.Unreadable",
            tableName: TotusStrings.table,
            value: "This isn’t an extension Totus can read.",
            comment: "Extension install sheet: the package or its manifest couldn't be read.")
        static let installFailed = NSLocalizedString(
            "Extensions.Install.Error.Install",
            tableName: TotusStrings.table,
            value: "Couldn’t add the extension.",
            comment: "Extension install sheet: adding the extension failed.")

        static let pageButtonExtensions = NSLocalizedString(
            "Extensions.PageButton.Extensions",
            tableName: TotusStrings.table,
            value: "Extensions",
            comment: "Page button: label of the button when it lists the actions of several extensions.")

        static let promptTitle = NSLocalizedString(
            "Extensions.Prompt.Title",
            tableName: TotusStrings.table,
            value: "“%@” asks for more access",
            comment: "Prompt when an extension asks for permissions while it runs. %@ is the extension's name.")

        static let promptPermissions = NSLocalizedString(
            "Extensions.Prompt.Permissions",
            tableName: TotusStrings.table,
            value: "Permissions: %@",
            comment: "Prompt when an extension asks for permissions: the permissions, separated by commas.")

        static let promptSites = NSLocalizedString(
            "Extensions.Prompt.Sites",
            tableName: TotusStrings.table,
            value: "Sites: %@",
            comment: "Prompt when an extension asks for permissions: the sites, separated by commas.")

        static let promptAllow = NSLocalizedString(
            "Extensions.Prompt.Allow",
            tableName: TotusStrings.table,
            value: "Allow",
            comment: "Prompt when an extension asks for permissions: grants them.")

        static let promptDontAllow = NSLocalizedString(
            "Extensions.Prompt.DontAllow",
            tableName: TotusStrings.table,
            value: "Don’t Allow",
            comment: "Prompt when an extension asks for permissions: refuses them.")

        static let settingsTitle = NSLocalizedString(
            "Extensions.Settings.Title",
            tableName: TotusStrings.table,
            value: "Extensions",
            comment: "Settings: title of the extensions page and its row.")

        static let settingsEmpty = NSLocalizedString(
            "Extensions.Settings.Empty",
            tableName: TotusStrings.table,
            value: "No extensions yet. Open an extension’s page in its store and tap “Add to Totus” at the bottom of the page, or install one from a file.",
            comment: "Settings > Extensions: shown when nothing is installed.")

        static let settingsInstallFromFile = NSLocalizedString(
            "Extensions.Settings.InstallFromFile",
            tableName: TotusStrings.table,
            value: "Install from File…",
            comment: "Settings > Extensions: picks a .zip, .crx or .xpi package to install.")

        static let settingsOff = NSLocalizedString(
            "Extensions.Settings.Off",
            tableName: TotusStrings.table,
            value: "Off",
            comment: "Settings > Extensions: an extension that is turned off.")

        static let settingsNoProfiles = NSLocalizedString(
            "Extensions.Settings.NoProfiles",
            tableName: TotusStrings.table,
            value: "Not running in any profile",
            comment: "Settings > Extensions: an extension that is on but runs in no profile.")

        static let settingsEnabled = NSLocalizedString(
            "Extensions.Settings.Enabled",
            tableName: TotusStrings.table,
            value: "Enabled",
            comment: "Settings > Extensions > an extension: turns it on or off.")

        static let settingsManifestVersion = NSLocalizedString(
            "Extensions.Settings.ManifestVersion",
            tableName: TotusStrings.table,
            value: "Manifest V%ld",
            comment: "Settings > Extensions > an extension: its manifest version, 2 or 3.")

        static let settingsLoadFailed = NSLocalizedString(
            "Extensions.Settings.LoadFailed",
            tableName: TotusStrings.table,
            value: "This extension couldn’t be loaded. You can remove it and add it again.",
            comment: "Settings > Extensions: an extension WebKit couldn't load.")

        static let settingsRemove = NSLocalizedString(
            "Extensions.Settings.Remove",
            tableName: TotusStrings.table,
            value: "Remove Extension",
            comment: "Settings > Extensions > an extension: removes it.")

        static let settingsRemoveTitle = NSLocalizedString(
            "Extensions.Settings.RemoveTitle",
            tableName: TotusStrings.table,
            value: "Remove “%@”?",
            comment: "Settings > Extensions: confirmation before removing an extension. %@ is its name.")

        static let settingsRemoveMessage = NSLocalizedString(
            "Extensions.Settings.RemoveMessage",
            tableName: TotusStrings.table,
            value: "What it stored in every profile is deleted with it.",
            comment: "Settings > Extensions: what removing an extension deletes.")

        static let settingsSaveFailed = NSLocalizedString(
            "Extensions.Settings.SaveFailed",
            tableName: TotusStrings.table,
            value: "Couldn’t save the change.",
            comment: "Settings > Extensions: a change couldn't be saved.")
        static let updateTitle = NSLocalizedString(
            "Extensions.Update.Title",
            tableName: TotusStrings.table,
            value: "Update Extension",
            comment: "Extension update sheet: title.")
        static let update = NSLocalizedString(
            "Extensions.Update.Update",
            tableName: TotusStrings.table,
            value: "Update",
            comment: "Extension update sheet: button that installs the version found.")
        static let updated = NSLocalizedString(
            "Extensions.Update.Updated",
            tableName: TotusStrings.table,
            value: "“%@” was updated.",
            comment: "Extension update sheet: shown once the extension is updated. %@ is its name.")
        static let upToDate = NSLocalizedString(
            "Extensions.Update.UpToDate",
            tableName: TotusStrings.table,
            value: "This is the version you have.",
            comment: "Extension update sheet: the store has the version already installed.")
        static let updateFailed = NSLocalizedString(
            "Extensions.Update.Error",
            tableName: TotusStrings.table,
            value: "Couldn’t update the extension. The version you had is kept.",
            comment: "Extension update sheet: updating failed and the previous version stays.")
        static let settingsCheckForUpdate = NSLocalizedString(
            "Extensions.Settings.CheckForUpdate",
            tableName: TotusStrings.table,
            value: "Check for Update",
            comment: "Settings > Extensions > an extension: looks for a newer version in the store it came from.")
        static let settingsUpdateFooter = NSLocalizedString(
            "Extensions.Settings.CheckForUpdate.Footer",
            tableName: TotusStrings.table,
            value: "Totus connects to the extension store only when you tap it, through the current profile’s network settings.",
            comment: "Settings > Extensions > an extension: footer under Check for Update.")
        static let settingsOptions = NSLocalizedString(
            "Extensions.Settings.Options",
            tableName: TotusStrings.table,
            value: "Open Options Page",
            comment: "Settings > Extensions > an extension: opens the extension's options page in a new tab.")
        static let settingsRevoke = NSLocalizedString(
            "Extensions.Settings.Revoke",
            tableName: TotusStrings.table,
            value: "Revoke",
            comment: "Settings > Extensions > an extension: takes back a permission or site it was granted.")
        static let settingsGrantsFooter = NSLocalizedString(
            "Extensions.Settings.Grants.Footer",
            tableName: TotusStrings.table,
            value: "If it needs something you revoked, it can ask again.",
            comment: "Settings > Extensions > an extension: footer under the sites it was granted.")
    }
}
// swiftlint:enable line_length
