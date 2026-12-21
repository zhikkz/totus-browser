// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import UIKit
import WebKit

/// What an extension asks the person for while it runs: more API permissions, or more sites.
struct TotusExtensionPermissionRequest: Equatable, Sendable {
    let extensionName: String
    let permissions: [String]
    let sites: [String]

    var title: String {
        String(format: TotusStrings.Extensions.promptTitle, extensionName)
    }

    var message: String {
        var lines: [String] = []
        if !permissions.isEmpty {
            lines.append(String(format: TotusStrings.Extensions.promptPermissions,
                                permissions.joined(separator: ", ")))
        }
        if !sites.isEmpty {
            lines.append(String(format: TotusStrings.Extensions.promptSites, sites.joined(separator: ", ")))
        }
        return lines.joined(separator: "\n")
    }

    /// The pattern that grants the page's site, kept so the person is not asked again on the next launch.
    static func hostPattern(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else { return nil }
        return "\(scheme)://\(host)/*"
    }
}

/// Answers what the extensions of a profile's controller ask of the app: the profile's windows and tabs, new tabs,
/// popups, and permissions they ask the person for. The controller's identifier is its profile.
@MainActor
final class TotusExtensionControllerDelegate: NSObject, WKWebExtensionControllerDelegate {
    typealias Ask = @MainActor (TotusExtensionPermissionRequest, TotusExtensionPresenting?) async -> Bool
    typealias RecordGrants = @MainActor (Set<String>, Set<String>, WKWebExtensionContext) -> Void

    private let tabs: TotusExtensionTabs
    private let ask: Ask
    private let recordGrants: RecordGrants

    init(tabs: TotusExtensionTabs = .shared,
         ask: @escaping Ask = TotusExtensionControllerDelegate.askPerson,
         recordGrants: @escaping RecordGrants = { permissions, hostPatterns, context in
             TotusExtensionRuntime.shared.recordGrants(permissions: permissions, hostPatterns: hostPatterns, to: context)
         }) {
        self.tabs = tabs
        self.ask = ask
        self.recordGrants = recordGrants
    }

    /// Asks with an alert over the page. Not being able to show it counts as no.
    static func askPerson(_ request: TotusExtensionPermissionRequest,
                          presenter: TotusExtensionPresenting?) async -> Bool {
        guard let presenter else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: request.title, message: request.message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: TotusStrings.Extensions.promptDontAllow, style: .cancel) { _ in
                continuation.resume(returning: false)
            })
            alert.addAction(UIAlertAction(title: TotusStrings.Extensions.promptAllow, style: .default) { _ in
                continuation.resume(returning: true)
            })
            if !presenter.totusPresentForExtension(alert) {
                continuation.resume(returning: false)
            }
        }
    }

    // MARK: - Windows and tabs

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        guard let profileID = controller.configuration.identifier else { return [] }
        return tabs.windows(ofProfile: profileID)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        guard let profileID = controller.configuration.identifier else { return nil }
        return tabs.focusedWindow(ofProfile: profileID)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let profileID = controller.configuration.identifier else { return nil }
        return try tabs.openTab(ofProfile: profileID,
                                url: configuration.url,
                                in: configuration.window as? TotusExtensionWindow,
                                after: configuration.parentTab as? TotusExtensionTab,
                                selects: configuration.shouldBeActive,
                                allowsPrivate: extensionContext.hasAccessToPrivateData)
    }

    /// A window of its own is not possible: its tabs open in the window in use.
    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        guard let profileID = controller.configuration.identifier else { return nil }
        let urls: [URL?] = configuration.tabURLs.isEmpty ? [nil] : configuration.tabURLs
        var opened: [TotusExtensionTab] = []
        for (index, url) in urls.enumerated() {
            opened.append(try tabs.openTab(ofProfile: profileID,
                                           url: url,
                                           in: nil,
                                           after: opened.last,
                                           selects: index == 0,
                                           allowsPrivate: extensionContext.hasAccessToPrivateData))
        }
        return opened.first.flatMap { tabs.window(of: $0) }
    }

    // MARK: - Actions

    func webExtensionController(_ controller: WKWebExtensionController,
                                didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        tabs.actionsDidChange()
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        guard let popup = action.popupViewController,
              let presenter = tabs.presenter(for: action.associatedTab as? TotusExtensionTab),
              presenter.totusPresentForExtension(popup) else {
            throw TotusExtensionTabError.noWindow
        }
    }

    // MARK: - Permissions

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext)
    async -> (Set<WKWebExtension.Permission>, Date?) {
        let names = Set(permissions.map(\.rawValue))
        let request = TotusExtensionPermissionRequest(extensionName: name(of: extensionContext),
                                                      permissions: names.sorted(),
                                                      sites: [])
        guard await ask(request, tabs.presenter(for: tab as? TotusExtensionTab)) else { return ([], nil) }
        recordGrants(names, [], extensionContext)
        return (permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        let request = TotusExtensionPermissionRequest(extensionName: name(of: extensionContext),
                                                      permissions: [],
                                                      sites: Set(urls.compactMap { $0.host() }).sorted())
        guard await ask(request, tabs.presenter(for: tab as? TotusExtensionTab)) else { return ([], nil) }
        recordGrants([], Set(urls.compactMap(TotusExtensionPermissionRequest.hostPattern(of:))), extensionContext)
        return (urls, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext)
    async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let patterns = Set(matchPatterns.map(\.string))
        let request = TotusExtensionPermissionRequest(extensionName: name(of: extensionContext),
                                                      permissions: [],
                                                      sites: TotusExtensionInstallModel.Details.sites(of: patterns))
        guard await ask(request, tabs.presenter(for: tab as? TotusExtensionTab)) else { return ([], nil) }
        recordGrants([], patterns, extensionContext)
        return (matchPatterns, nil)
    }

    private func name(of context: WKWebExtensionContext) -> String {
        context.webExtension.displayName ?? TotusExtensionRuntime.shared.installed(withContext: context)?.name ?? ""
    }
}
