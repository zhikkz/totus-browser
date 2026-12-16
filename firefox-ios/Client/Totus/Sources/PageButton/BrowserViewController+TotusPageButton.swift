// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import UIKit

/// The floating button over the web page (D39): the selected tab's videos, and adding the extension of a store page.
extension BrowserViewController {
    /// Shows the page button for the selected tab's page, or hides it.
    func totusUpdatePageButton() {
        let tab = tabManager.selectedTab
        let sniffer = tab?.getContentScript(name: TotusMediaSniffer.name()) as? TotusMediaSniffer
        let state = TotusPageButtonState(page: sniffer?.page ?? TotusPageMedia(),
                                         offersExtension: totusStoreLink(of: tab) != nil)
        totusPageButton.update(state, theme: currentTheme())
    }

    func totusPageButtonTapped(_ action: TotusPageButtonState.Action) {
        guard let tab = tabManager.selectedTab else { return }
        switch action {
        case .videos:
            totusPresentMediaList(for: tab)
        case .addExtension:
            totusPresentExtensionInstall(for: tab)
        }
    }

    /// The store link of the tab's page while extensions run.
    private func totusStoreLink(of tab: Tab?) -> TotusExtensionStoreLink? {
        guard TotusExtensionRuntime.shared.isRunning, let url = tab?.url else { return nil }
        return TotusExtensionStoreLink(url: url)
    }

    /// Fetches the extension of the tab's store page through the tab's profile, and shows what adding it means.
    private func totusPresentExtensionInstall(for tab: Tab) {
        guard let link = totusStoreLink(of: tab) else { return }
        let context = TotusTabRequestContext(tab: tab)
        let profiles = TotusProfileManager.shared.profiles.map {
            TotusExtensionInstallModel.ProfileChoice(id: $0.id, name: TotusProfilesModel.displayName(of: $0))
        }
        let model = TotusExtensionInstallModel(installer: TotusExtensionInstaller(),
                                               profiles: profiles,
                                               selectedProfile: tab.totusProfileKey)
        let sheet = TotusExtensionInstallView(model: model) { [weak self] in
            model.close()
            self?.dismiss(animated: true)
        }
        present(UIHostingController(rootView: sheet), animated: true)
        Task {
            await model.load(source: link.source, storeID: link.storeID) {
                try await TotusExtensionDownload.package(for: link) { request in
                    try await TotusTabRequests.shared.data(for: request, context: context)
                }
            }
        }
    }
}
