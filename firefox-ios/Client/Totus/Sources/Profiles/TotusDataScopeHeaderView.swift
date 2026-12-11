// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

/// The top of Settings > Data Management and Website Data: a button that shows which profile's data the page is
/// about and opens a menu of the choices, with an optional note under it.
final class TotusDataScopeHeaderView: UIView, ThemeApplicable {
    struct Choice: Sendable {
        let title: String
        let isSelected: Bool
        let select: @MainActor @Sendable () -> Void
    }

    private enum UX {
        static let margin: CGFloat = 16
        static let spacing: CGFloat = 6
    }

    private let button = UIButton(configuration: .plain())
    private let noteLabel = UILabel()
    private let titleFormat: String

    /// `titleFormat` takes the name of the selection, as in "Clear data of: %@"; `note` explains the choices.
    init(titleFormat: String, note: String?) {
        self.titleFormat = titleFormat
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 60))
        preservesSuperviewLayoutMargins = true

        button.configuration?.imagePlacement = .trailing
        button.configuration?.imagePadding = UX.spacing
        button.configuration?.contentInsets = .zero
        button.configuration?.image = UIImage(named: StandardImageIdentifiers.ExtraSmall.chevronDown)?
            .withRenderingMode(.alwaysTemplate)
        button.contentHorizontalAlignment = .leading
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "TotusDataScopeButton"

        noteLabel.text = note
        noteLabel.isHidden = note == nil
        noteLabel.numberOfLines = 0
        noteLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        noteLabel.adjustsFontForContentSizeCategory = true

        let stack = UIStackView(arrangedSubviews: [button, noteLabel])
        stack.axis = .vertical
        stack.spacing = UX.spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: UX.margin),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -UX.spacing),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows `selection` and offers the choices.
    func configure(selection: String, choices: [Choice]) {
        let text = String(format: titleFormat, selection)
        var title = AttributedString(text)
        title.font = UIFont.preferredFont(forTextStyle: .body)
        if let range = title.range(of: selection, options: .backwards) {
            title[range].font = UIFont.preferredFont(forTextStyle: .headline)
        }
        button.configuration?.attributedTitle = title
        button.accessibilityLabel = text
        button.menu = UIMenu(children: choices.map { choice in
            UIAction(title: choice.title, state: choice.isSelected ? .on : .off) { _ in
                MainActor.assumeIsolated { choice.select() }
            }
        })
    }

    func applyTheme(theme: Theme) {
        button.configuration?.baseForegroundColor = theme.colors.textPrimary
        button.tintColor = theme.colors.iconSecondary
        noteLabel.textColor = theme.colors.textSecondary
    }
}

extension UITableView {
    /// Gives the table header view the height its content needs at the table's width.
    func totusSizeHeaderToFit() {
        guard let header = tableHeaderView, bounds.width > 0 else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        guard header.frame.height != size.height || header.frame.width != bounds.width else { return }
        header.frame.size = CGSize(width: bounds.width, height: size.height)
        tableHeaderView = header
    }
}
