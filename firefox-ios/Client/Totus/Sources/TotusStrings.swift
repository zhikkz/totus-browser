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
}
// swiftlint:enable line_length
