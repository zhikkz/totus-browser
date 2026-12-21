// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

/// The window's browser shows extensions' popups and questions, from the page button when it shows.
extension BrowserViewController: TotusExtensionPresenting {
    @discardableResult
    func totusPresentForExtension(_ controller: UIViewController) -> Bool {
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        guard presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed else { return false }
        if let popover = controller.popoverPresentationController {
            if let button = totusPageButton.button, totusPageButton.isShowingButton {
                popover.sourceView = button
                popover.sourceRect = button.bounds
            } else {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
        }
        presenter.present(controller, animated: true)
        return true
    }

    func totusExtensionActionsDidChange() {
        totusUpdatePageButton()
    }
}
