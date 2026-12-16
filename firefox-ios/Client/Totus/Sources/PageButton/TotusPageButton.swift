// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// What the floating button over the web page offers for the selected tab (D39): the page's videos, and adding the
/// extension of a store page. With both, it opens a menu.
struct TotusPageButtonState: Equatable, Sendable {
    enum Media: Equatable, Sendable {
        case none
        case videos(Int)
        case protected
    }

    enum Action: Equatable, Sendable {
        case addExtension
        case videos
    }

    static let hidden = TotusPageButtonState(media: .none)

    var media: Media
    var offersExtension: Bool

    init(media: Media, offersExtension: Bool = false) {
        self.media = media
        self.offersExtension = offersExtension
    }

    /// A page that only feeds a player through MediaSource has no videos to offer.
    init(page: TotusPageMedia, offersExtension: Bool = false) {
        if page.isProtected {
            media = .protected
        } else if page.candidates.isEmpty {
            media = .none
        } else {
            media = .videos(page.candidates.count)
        }
        self.offersExtension = offersExtension
    }

    var actions: [Action] {
        (offersExtension ? [.addExtension] : []) + (media == .none ? [] : [.videos])
    }

    var isVisible: Bool {
        !actions.isEmpty
    }

    var symbolName: String? {
        guard actions.first != .addExtension else { return "puzzlepiece.extension.fill" }
        switch media {
        case .none: return nil
        case .videos: return "play.rectangle.fill"
        case .protected: return "lock.fill"
        }
    }

    var title: String? {
        guard actions.first != .addExtension else { return TotusStrings.Extensions.addToTotus }
        guard case .videos(let count) = media else { return nil }
        return count.formatted()
    }

    var accessibilityLabel: String? {
        actions.first.flatMap(label(of:))
    }

    /// What the action is called, in the menu and to VoiceOver.
    func label(of action: Action) -> String? {
        switch (action, media) {
        case (.addExtension, _):
            return TotusStrings.Extensions.addToTotus
        case (.videos, .videos(let count)):
            return String.localizedStringWithFormat(TotusStrings.Media.accessibilityCount, count)
        case (.videos, .protected):
            return TotusStrings.Media.accessibilityProtected
        case (.videos, .none):
            return nil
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
    private let onTap: @MainActor (TotusPageButtonState.Action) -> Void
    private(set) var button: TotusPageButton?

    /// `host` is the content area; `showsWebPage` says whether it shows the web page now.
    init(host: UIView,
         showsWebPage: @escaping @MainActor () -> Bool,
         onTap: @escaping @MainActor (TotusPageButtonState.Action) -> Void) {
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
        button.menu = state.actions.count > 1 ? menu(for: state) : nil
        button.showsMenuAsPrimaryAction = button.menu != nil
        button.isHidden = false
        host.bringSubviewToFront(button)
    }

    func applyTheme(_ theme: Theme) {
        button?.applyTheme(theme: theme)
    }

    private func makeButton(in host: UIView, theme: Theme) -> TotusPageButton {
        let button = TotusPageButton()
        button.applyTheme(theme: theme)
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let actions = button?.pageState.actions, actions.count == 1 else { return }
            self?.onTap(actions[0])
        }, for: .primaryActionTriggered)
        host.addSubview(button)
        let safeArea = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -UX.inset),
            button.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -UX.inset)
        ])
        self.button = button
        return button
    }

    private func menu(for state: TotusPageButtonState) -> UIMenu {
        UIMenu(children: state.actions.map { action in
            UIAction(title: state.label(of: action) ?? "") { [weak self] _ in self?.onTap(action) }
        })
    }
}
