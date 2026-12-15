// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// The line at the top of the bookmarks panel that says whose bookmarks it shows. It sits above the panel's
/// safe area, which it moves down by its height, so that the bookmarks and the empty folder page both start
/// under it.
final class TotusBookmarksLibraryBanner: UIView, ThemeApplicable {
    static let accessibilityIdentifier = "TotusBookmarks.Library"

    private enum UX {
        static let spacing: CGFloat = 8
    }

    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        preservesSuperviewLayoutMargins = true
        isHidden = true

        label.numberOfLines = 0
        label.font = UIFont.preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityIdentifier = Self.accessibilityIdentifier
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: UX.spacing),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -UX.spacing),
            label.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var text: String? { label.text }

    func install(in viewController: UIViewController) {
        let view = viewController.view!
        view.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        ])
    }

    /// Shows `text`, or nothing when it is nil.
    func configure(text: String?, in viewController: UIViewController) {
        label.text = text
        isHidden = text == nil
        viewController.view.setNeedsLayout()
    }

    /// Called as the view controller lays out its views: makes room for the banner above its safe area.
    func adjustSafeArea(of viewController: UIViewController) {
        guard let view = viewController.view else { return }
        let width = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        let height = isHidden || width <= 0 ? 0 : systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height.rounded(.up)
        if viewController.additionalSafeAreaInsets.top != height {
            viewController.additionalSafeAreaInsets.top = height
        }
    }

    func applyTheme(theme: Theme) {
        backgroundColor = theme.colors.layer1
        label.textColor = theme.colors.textSecondary
    }
}

extension TotusProfileManager {
    /// Whose bookmarks the window's profile uses, as the bookmarks panel says it. nil while there is only the
    /// default profile.
    func bookmarksLibraryTitle(in window: WindowUUID) -> String? {
        guard list.profiles.count > 1 else { return nil }
        guard let profile = list.profile(withID: currentProfileID(in: window) ?? TotusProfile.defaultID),
              !profile.isDefault
        else { return TotusStrings.Profiles.libraryDefault }
        return profile.sharesBookmarks ? TotusStrings.Profiles.libraryShared : TotusStrings.Profiles.librarySeparate
    }
}
