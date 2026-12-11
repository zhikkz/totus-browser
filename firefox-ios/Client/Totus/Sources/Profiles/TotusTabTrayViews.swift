// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

extension TotusProfileColor {
    var uiColor: UIColor {
        switch self {
        case .blue: return .systemBlue
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .teal: return .systemTeal
        case .yellow: return .systemYellow
        case .gray: return .systemGray
        }
    }
}

/// The name and color of a tab's profile, on its cell in the tab tray.
final class TotusTabProfileBadgeView: UIView {
    private enum UX {
        static let margin: CGFloat = 6
        static let dotSize: CGFloat = 8
        static let spacing: CGFloat = 4
        static let horizontalPadding: CGFloat = 6
        static let verticalPadding: CGFloat = 3
    }

    private let dot = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = UIColor.systemBackground.withAlphaComponent(0.9)
        layer.cornerCurve = .continuous

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = UX.dotSize / 2
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.preferredFont(forTextStyle: .caption2)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.lineBreakMode = .byTruncatingTail
        addSubview(dot)
        addSubview(label)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: UX.dotSize),
            dot.heightAnchor.constraint(equalToConstant: UX.dotSize),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: UX.horizontalPadding),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: UX.spacing),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -UX.horizontalPadding),
            label.topAnchor.constraint(equalTo: topAnchor, constant: UX.verticalPadding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -UX.verticalPadding)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    /// Shows the mark in the bottom leading corner of `container`, or hides the badge without one.
    func show(_ mark: TotusTabProfileMark?, in container: UIView) {
        if superview !== container {
            removeFromSuperview()
            container.addSubview(self)
            NSLayoutConstraint.activate([
                leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: UX.margin),
                bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -UX.margin),
                trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -UX.margin)
            ])
        }
        container.bringSubviewToFront(self)
        isHidden = mark == nil
        dot.backgroundColor = mark?.color.uiColor
        label.text = mark?.name
    }

    /// The accessibility label of a tab cell that shows the mark.
    static func accessibilityLabel(_ label: String?, with mark: TotusTabProfileMark?) -> String? {
        guard let mark else { return label }
        return String(format: TotusStrings.Profiles.trayTabProfile, label ?? "", mark.name)
    }
}

/// The menu above the tab tray's tabs: the profile whose tabs it lists, or all of them.
final class TotusTabTrayProfileHeader: UIView, ThemeApplicable {
    private enum UX {
        static let height: CGFloat = 44
        static let margin: CGFloat = 16
        static let spacing: CGFloat = 6
        static let dotSize: CGFloat = 10
    }

    var onChoose: (@MainActor (TotusTrayProfileChoice) -> Void)?

    private let button = UIButton(configuration: .plain())
    private let chevron = UIImageView()
    private lazy var heightConstraint = heightAnchor.constraint(equalToConstant: 0)

    /// The height the header takes: none while there is a single profile.
    var preferredHeight: CGFloat { isHidden ? 0 : UX.height }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "TotusTabTrayProfileHeader"

        button.translatesAutoresizingMaskIntoConstraints = false
        button.configuration?.imagePadding = UX.spacing
        button.configuration?.contentInsets = .zero
        button.contentHorizontalAlignment = .leading
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "TotusTabTrayProfileButton"
        button.accessibilityHint = TotusStrings.Profiles.trayPickerHint
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.image = UIImage(named: StandardImageIdentifiers.ExtraSmall.chevronDown)?.withRenderingMode(.alwaysTemplate)
        chevron.isAccessibilityElement = false
        addSubview(button)
        addSubview(chevron)
        NSLayoutConstraint.activate([
            heightConstraint,
            button.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: UX.margin),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            chevron.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: UX.spacing),
            chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            chevron.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor,
                                              constant: -UX.margin)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows the choice and offers the other profiles; hidden while there is a single profile.
    func update(profiles: [TotusProfile], choice: TotusTrayProfileChoice) {
        isHidden = profiles.count <= 1
        heightConstraint.constant = preferredHeight

        let current = choice.profileID.flatMap { id in profiles.first { $0.id == id } }
        let title = current.map(TotusProfilesModel.displayName(of:)) ?? TotusStrings.Profiles.trayAllProfiles
        var attributedTitle = AttributedString(title)
        attributedTitle.font = UIFont.preferredFont(forTextStyle: .headline)
        button.configuration?.attributedTitle = attributedTitle
        button.configuration?.image = Self.image(for: current?.color)
        button.accessibilityLabel = String(format: TotusStrings.Profiles.trayPickerLabel, title)

        let profileActions = profiles.map { profile in
            action(title: TotusProfilesModel.displayName(of: profile),
                   image: Self.image(for: profile.color),
                   choice: .profile(profile.id),
                   current: choice)
        }
        let allAction = action(title: TotusStrings.Profiles.trayAllProfiles,
                               image: Self.image(for: nil),
                               choice: .allProfiles,
                               current: choice)
        button.menu = UIMenu(children: [UIMenu(options: .displayInline, children: profileActions), allAction])
    }

    func applyTheme(theme: Theme) {
        backgroundColor = theme.isNova ? theme.colors.layer1 : theme.colors.layer3
        button.configuration?.baseForegroundColor = theme.colors.textPrimary
        chevron.tintColor = theme.colors.iconSecondary
    }

    private func action(title: String,
                        image: UIImage?,
                        choice: TotusTrayProfileChoice,
                        current: TotusTrayProfileChoice) -> UIAction {
        UIAction(title: title, image: image, state: choice == current ? .on : .off) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChoose?(choice) }
        }
    }

    /// A dot of the profile's color, or a grid of the colors for all profiles.
    private static func image(for color: TotusProfileColor?) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: UX.dotSize, weight: .bold)
        guard let color else {
            return UIImage(systemName: "square.grid.2x2.fill", withConfiguration: configuration)?
                .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        }
        return UIImage(systemName: "circle.fill", withConfiguration: configuration)?
            .withTintColor(color.uiColor, renderingMode: .alwaysOriginal)
    }
}

extension TotusTrayProfileChoice {
    var profileID: UUID? {
        if case .profile(let id) = self { return id }
        return nil
    }
}
