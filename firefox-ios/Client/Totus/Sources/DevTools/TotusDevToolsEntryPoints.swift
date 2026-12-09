// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MenuKit
import SwiftUI
import UIKit
import WebKit

/// Opens the developer tools panel; the main menu reaches it through its navigation handler.
protocol TotusDevToolsNavigating: AnyObject {
    @MainActor
    func showTotusDeveloperTools()
}

/// Accessibility identifiers, which the UI tests use as well.
enum TotusDevToolsIdentifiers {
    static let menuItem = "MainMenu.TotusDeveloperTools"
    static let menuIcon = "developerToolsLarge"
    static let showEruda = "TotusDevTools.ShowEruda"
    static let response = "TotusDevTools.Response"
    static let source = "TotusDevTools.Source"
    static let cookies = "TotusDevTools.Cookies"
    static let storage = "TotusDevTools.Storage"
    static let console = "TotusDevTools.Console"
    static let done = "TotusDevTools.Done"
    static let loadOriginal = "TotusDevTools.LoadOriginal"
    static let code = "TotusDevTools.Code"
    static let run = "TotusDevTools.Run"
}

extension MainMenuConfigurationUtility {
    /// The main menu's Developer Tools item, for web pages only.
    @MainActor
    func configureTotusDeveloperToolsItem(with uuid: WindowUUID, tabInfo: MainMenuTabInfo) -> MenuElement? {
        guard TotusDevTools.shared.isEnabled,
              !tabInfo.isHomepage,
              let scheme = tabInfo.url?.scheme?.lowercased(),
              ["http", "https"].contains(scheme)
        else { return nil }
        return MenuElement(
            title: TotusStrings.DevTools.title,
            iconName: TotusDevToolsIdentifiers.menuIcon,
            isEnabled: true,
            isActive: false,
            a11yLabel: TotusStrings.DevTools.title,
            a11yHint: "",
            a11yId: TotusDevToolsIdentifiers.menuItem,
            action: {
                store.dispatch(
                    MainMenuAction(
                        windowUUID: uuid,
                        actionType: MainMenuActionType.tapNavigateToDestination,
                        navigationDestination: MenuNavigationDestination(.totusDeveloperTools),
                        telemetryInfo: TelemetryInfo(isHomepage: tabInfo.isHomepage)
                    )
                )
            }
        )
    }
}

extension BrowserCoordinator: TotusDevToolsNavigating {
    func showTotusDeveloperTools() {
        browserViewController.totusPresentDeveloperTools()
    }
}

extension BrowserViewController {
    /// Presents the native developer tools panel for the selected tab.
    func totusPresentDeveloperTools() {
        let webView = tabManager.selectedTab?.webView
        let inspector = webView.flatMap { webView -> TotusWebViewInspector? in
            guard let scheme = webView.url?.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
                return nil
            }
            return TotusWebViewInspector(webView: webView, devTools: .shared)
        }
        let panel = TotusDevToolsView(inspector: inspector) { [weak self] in
            self?.dismiss(animated: true)
        }
        let controller = UIHostingController(rootView: panel)
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
        }
        present(controller, animated: true)
    }

    /// ⌘⌥I: shows or hides Eruda in the selected tab.
    @objc
    func totusToggleEruda() {
        guard let webView = tabManager.selectedTab?.webView,
              let scheme = webView.url?.scheme?.lowercased(),
              ["http", "https"].contains(scheme)
        else { return }
        Task {
            await TotusDevTools.shared.toggle(in: webView)
        }
    }

    var totusDevToolsKeyCommands: [UIKeyCommand] {
        guard TotusDevTools.shared.isEnabled else { return [] }
        return [
            UIKeyCommand(title: TotusStrings.DevTools.toggleKeyCommand,
                         action: #selector(totusToggleEruda),
                         input: "i",
                         modifierFlags: [.command, .alternate])
        ]
    }
}
