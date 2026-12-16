// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// What the floating button over the web page shows for the selected tab (D39).
struct TotusPageButtonState: Equatable, Sendable {
    enum Media: Equatable, Sendable {
        case none
        case videos(Int)
        case protected
    }

    static let hidden = TotusPageButtonState(media: .none)

    var media: Media

    init(media: Media) {
        self.media = media
    }

    /// A page that only feeds a player through MediaSource has nothing to offer, so it shows no button.
    init(page: TotusPageMedia) {
        if page.isProtected {
            media = .protected
        } else if page.candidates.isEmpty {
            media = .none
        } else {
            media = .videos(page.candidates.count)
        }
    }

    var isVisible: Bool {
        media != .none
    }

    var symbolName: String? {
        switch media {
        case .none: return nil
        case .videos: return "play.rectangle.fill"
        case .protected: return "lock.fill"
        }
    }

    var title: String? {
        guard case .videos(let count) = media else { return nil }
        return count.formatted()
    }

    var accessibilityLabel: String? {
        switch media {
        case .none:
            return nil
        case .videos(let count):
            return String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, count)
        case .protected:
            return TotusStrings.Media.accessibilityProtected
        }
    }
}

/// The capsule that floats at the bottom trailing corner of the web page.
final class TotusPageButton: UIButton, ThemeApplicable {
    static let identifier = "TotusPageButton"

    private enum UX {
        static let imagePadding: CGFloat = 6
        static let insets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        static let borderWidth: CGFloat = 0.5
        static let shadowRadius: CGFloat = 6
        static let shadowOpacity: Float = 0.25
        static let shadowOffset = CGSize(width: 0, height: 2)
    }

    private(set) var pageState = TotusPageButtonState.hidden

    override init(frame: CGRect) {
        super.init(frame: frame)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.imagePadding = UX.imagePadding
        configuration.contentInsets = UX.insets
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = FXFontStyles.Bold.subheadline.scaledFont()
            return outgoing
        }
        configuration.background.strokeWidth = UX.borderWidth
        self.configuration = configuration
        accessibilityIdentifier = Self.identifier
        maximumContentSizeCategory = .extraExtraExtraLarge
        showsLargeContentViewer = true
        scalesLargeContentImage = true
        addInteraction(UILargeContentViewerInteraction())
        isPointerInteractionEnabled = true
        layer.shadowRadius = UX.shadowRadius
        layer.shadowOpacity = UX.shadowOpacity
        layer.shadowOffset = UX.shadowOffset
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ state: TotusPageButtonState) {
        pageState = state
        let image = state.symbolName.flatMap { UIImage(systemName: $0) }
        configuration?.image = image
        configuration?.title = state.title
        accessibilityLabel = state.accessibilityLabel
        largeContentTitle = state.accessibilityLabel
        largeContentImage = image
    }

    func applyTheme(theme: Theme) {
        let colors = theme.colors
        configuration?.baseBackgroundColor = colors.layerSurfaceMedium
        configuration?.baseForegroundColor = colors.textPrimary
        configuration?.background.strokeColor = colors.borderPrimary
        layer.shadowColor = colors.shadowDefault.cgColor
    }
}

/// Keeps the floating page button of a window: it shows while the selected tab's page has videos or is protected and
/// the web page is what the content area shows, above the page.
@MainActor
final class TotusPageButtonPresenter {
    private enum UX {
        static let inset: CGFloat = 16
    }

    private weak var host: UIView?
    private let showsWebPage: @MainActor () -> Bool
    private let onTap: @MainActor () -> Void
    private(set) var button: TotusPageButton?

    /// `host` is the content area; `showsWebPage` says whether it shows the web page now.
    init(host: UIView,
         showsWebPage: @escaping @MainActor () -> Bool,
         onTap: @escaping @MainActor () -> Void) {
        self.host = host
        self.showsWebPage = showsWebPage
        self.onTap = onTap
    }

    var isShowingButton: Bool {
        guard let button else { return false }
        return !button.isHidden
    }

    func update(_ state: TotusPageButtonState, theme: Theme) {
        guard state.isVisible, showsWebPage(), let host else {
            button?.isHidden = true
            return
        }
        let button = self.button ?? makeButton(in: host, theme: theme)
        button.show(state)
        button.isHidden = false
        host.bringSubviewToFront(button)
    }

    func applyTheme(_ theme: Theme) {
        button?.applyTheme(theme: theme)
    }

    private func makeButton(in host: UIView, theme: Theme) -> TotusPageButton {
        let button = TotusPageButton()
        button.applyTheme(theme: theme)
        button.addAction(UIAction { [weak self] _ in self?.onTap() }, for: .primaryActionTriggered)
        host.addSubview(button)
        let safeArea = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -UX.inset),
            button.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -UX.inset)
        ])
        self.button = button
        return button
    }
}
