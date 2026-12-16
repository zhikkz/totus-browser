// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// What the floating button over the web page offers for the selected tab (D39): the page's videos, adding the
/// extension of a store page, and the actions of the profile's extensions. With more than one, it opens a menu.
struct TotusPageButtonState: Equatable, Sendable {
    enum Media: Equatable, Sendable {
        case none
        case videos(Int)
        case protected
    }

    enum Action: Equatable, Sendable {
        case addExtension
        case videos
        /// The action of the extension with this context identifier.
        case extensionAction(String)
    }

    /// An extension's action for the tab.
    struct ExtensionItem: Equatable, Sendable {
        let id: String
        let title: String
        let badge: String
        let isEnabled: Bool
    }

    static let hidden = TotusPageButtonState(media: .none)

    var media: Media
    var offersExtension: Bool
    var extensionItems: [ExtensionItem]

    init(media: Media, offersExtension: Bool = false, extensionItems: [ExtensionItem] = []) {
        self.media = media
        self.offersExtension = offersExtension
        self.extensionItems = extensionItems
    }

    /// A page that only feeds a player through MediaSource has no videos to offer.
    init(page: TotusPageMedia, offersExtension: Bool = false, extensionItems: [ExtensionItem] = []) {
        if page.isProtected {
            media = .protected
        } else if page.candidates.isEmpty {
            media = .none
        } else {
            media = .videos(page.candidates.count)
        }
        self.offersExtension = offersExtension
        self.extensionItems = extensionItems
    }

    var actions: [Action] {
        (offersExtension ? [.addExtension] : [])
            + (media == .none ? [] : [.videos])
            + extensionItems.map { .extensionAction($0.id) }
    }

    var isVisible: Bool {
        !actions.isEmpty
    }

    var symbolName: String? {
        switch actions.first {
        case .addExtension: return "puzzlepiece.extension.fill"
        case .extensionAction: return "puzzlepiece.extension"
        case .videos: return media == .protected ? "lock.fill" : "play.rectangle.fill"
        case nil: return nil
        }
    }

    var title: String? {
        switch (actions.first, media) {
        case (.addExtension, _): return TotusStrings.Extensions.addToTotus
        case (.videos, .videos(let count)): return count.formatted()
        default: return nil
        }
    }

    var accessibilityLabel: String? {
        guard let first = actions.first else { return nil }
        if case .extensionAction = first, actions.count > 1 { return TotusStrings.Extensions.pageButtonExtensions }
        return label(of: first)
    }

    func isEnabled(_ action: Action) -> Bool {
        guard case .extensionAction(let id) = action else { return true }
        return extensionItems.first { $0.id == id }?.isEnabled ?? false
    }

    /// What the action is called, in the menu and to VoiceOver.
    func label(of action: Action) -> String? {
        switch (action, media) {
        case (.addExtension, _):
            return TotusStrings.Extensions.addToTotus
        case (.extensionAction(let id), _):
            guard let item = extensionItems.first(where: { $0.id == id }) else { return nil }
            return item.badge.isEmpty ? item.title : "\(item.title) (\(item.badge))"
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

/// Keeps the floating page button of a window: it shows while the selected tab's page offers something and the web
/// page is what the content area shows, above the page.
@MainActor
final class TotusPageButtonPresenter {
    private enum UX {
        static let inset: CGFloat = 16
    }

    private weak var host: UIView?
    private let showsWebPage: @MainActor () -> Bool
    private let onTap: @MainActor (TotusPageButtonState.Action) -> Void
    private let image: @MainActor (TotusPageButtonState.Action) -> UIImage?
    private(set) var button: TotusPageButton?

    /// `host` is the content area; `showsWebPage` says whether it shows the web page now; `image` gives the menu's
    /// icon of an action.
    init(host: UIView,
         showsWebPage: @escaping @MainActor () -> Bool,
         onTap: @escaping @MainActor (TotusPageButtonState.Action) -> Void,
         image: @escaping @MainActor (TotusPageButtonState.Action) -> UIImage? = { _ in nil }) {
        self.host = host
        self.showsWebPage = showsWebPage
        self.onTap = onTap
        self.image = image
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
            guard let state = button?.pageState, state.actions.count == 1, state.isEnabled(state.actions[0]) else {
                return
            }
            self?.onTap(state.actions[0])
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

    /// The page's own actions, then those of the extensions.
    private func menu(for state: TotusPageButtonState) -> UIMenu {
        let items = state.actions.map { action in
            UIAction(title: state.label(of: action) ?? "",
                     image: image(action),
                     attributes: state.isEnabled(action) ? [] : .disabled) { [weak self] _ in self?.onTap(action) }
        }
        let extensionCount = state.extensionItems.count
        let groups = [Array(items.dropLast(extensionCount)), Array(items.suffix(extensionCount))]
        return UIMenu(children: groups.filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) })
    }
}
