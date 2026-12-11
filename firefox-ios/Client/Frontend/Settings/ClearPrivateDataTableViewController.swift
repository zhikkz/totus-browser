// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import Shared
import Common
import ComponentLibrary

class ClearPrivateDataTableViewController: ThemedTableViewController, FeatureFlaggable {
    override var shouldUsePrivateOverride: Bool { return true }
    override var shouldBeInPrivateTheme: Bool { return false }

    private var clearButton: UITableViewCell?

    private enum Section {
        case browserDataTransfer
        case websiteData
        case toggles
        case clearButton
    }

    private var usesUpdatedSyncStrings: Bool {
        featureFlagsProvider.isEnabled(.syncStringUpdates)
    }

    private let historyClearableIndex = 0

    private enum Keys: String {
        case keyTogglesPref = "clearprivatedata.toggles"
    }

    private var profile: Profile
    private var tabManager: TabManager
    private let browserDataTransferAvailability: BrowserDataTransferAvailability
#if TOTUS
    // TOTUS: whose data is cleared, the window's profile until the user chooses another.
    private var totusScope: TotusDataScope
    private var totusScopeHeader: TotusDataScopeHeaderView?
#endif

    var browserDataTransferActions: [BrowserDataTransferDirection: () -> Void] = [:]

    private lazy var browserDataTransferRows: [BrowserDataTransferDirection] = [.import].filter {
        browserDataTransferActions[$0] != nil && browserDataTransferAvailability.isAvailable($0)
    }

    private var sections: [Section] {
        let transferSections: [Section] = browserDataTransferRows.isEmpty ? [] : [.browserDataTransfer]
        return transferSections + [.websiteData, .toggles, .clearButton]
    }

    private typealias DefaultCheckedState = Bool

    private lazy var clearables: [(clearable: Clearable, checked: DefaultCheckedState)] = {
        var items: [(clearable: Clearable, checked: DefaultCheckedState)] = [
            (HistoryClearable(profile: profile, tabManager: tabManager), true),
            (CacheClearable(), true),
            (CookiesClearable(), true),
            (SiteDataClearable(), true),
            (TrackingProtectionClearable(), true),
            (DownloadedFilesClearable(), false), // Don't clear downloaded files by default
        ]

        let spotlightConfig = FxNimbus.shared.features.spotlightSearch.value()
        if spotlightConfig.enabled {
            items.append((SpotlightClearable(), false)) // On device only, so don't clear by default.)
        }

        return items
    }()

    private lazy var toggles: [Bool] = {
        // If the number of saved toggles doesn't match the number of clearables, just reset
        // and return the default values for the clearables.
        if let savedToggles = self.profile.prefs.arrayForKey(Keys.keyTogglesPref.rawValue) as? [Bool],
            savedToggles.count == self.clearables.count {
            return savedToggles
        }

        return self.clearables.map { $0.checked }
    }()

    private var clearButtonEnabled = true {
        didSet {
            let textWarningColor = currentTheme().colors.textCritical
            let textDisabledColor = currentTheme().colors.textDisabled
            clearButton?.textLabel?.textColor = clearButtonEnabled ? textWarningColor : textDisabledColor
        }
    }

    init(profile: Profile,
         tabManager: TabManager,
         browserDataTransferAvailability: BrowserDataTransferAvailability = BrowserDataTransferAvailability()) {
        self.profile = profile
        self.tabManager = tabManager
        self.browserDataTransferAvailability = browserDataTransferAvailability
#if TOTUS
        // TOTUS: the window's profile to start with.
        self.totusScope = .only(TotusProfileManager.shared.currentProfileID(in: tabManager.windowUUID))
#endif

        super.init(windowUUID: tabManager.windowUUID)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = .SettingsDataManagementTitle

        tableView.register(ThemedTableSectionHeaderFooterView.self,
                           forHeaderFooterViewReuseIdentifier: ThemedTableSectionHeaderFooterView.cellIdentifier)

        let footer = ThemedTableSectionHeaderFooterView(frame: CGRect(width: tableView.bounds.width,
                                                                      height: SettingsUX.TableViewHeaderFooterHeight))
        footer.applyTheme(theme: currentTheme())
        tableView.tableFooterView = footer
#if TOTUS
        // TOTUS: chooses whose data is cleared.
        let header = TotusDataScopeHeaderView(titleFormat: TotusStrings.DataManagement.scope,
                                              note: TotusStrings.DataManagement.sharedNote)
        header.applyTheme(theme: currentTheme())
        tableView.tableHeaderView = header
        totusScopeHeader = header
        totusUpdateScopeHeader()
#endif
    }

#if TOTUS
    // TOTUS: the scope header's height and theme.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tableView.totusSizeHeaderToFit()
    }

    override func applyTheme() {
        super.applyTheme()
        totusScopeHeader?.applyTheme(theme: currentTheme())
    }
#endif

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = dequeueCellFor(indexPath: indexPath)
        cell.applyTheme(theme: currentTheme())
        cell.accessibilityTraits = .none
        cell.accessibilityIdentifier = nil
        switch sections[indexPath.section] {
        case .browserDataTransfer:
            cell.textLabel?.text = .BrowserDataTransfer.Settings.ImportButton
            cell.textLabel?.textColor = currentTheme().colors.actionPrimary
            cell.textLabel?.numberOfLines = 0
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = AccessibilityIdentifiers.Settings.ClearData.importBrowserData
            return cell
        case .websiteData:
            cell.accessoryType = .disclosureIndicator
            cell.textLabel?.text = .SettingsWebsiteDataTitle
            cell.accessibilityIdentifier = AccessibilityIdentifiers.Settings.ClearData.websiteDataSection
            clearButton = cell
            return cell
        case .toggles:
#if TOTUS
            // TOTUS: the row's clearable among those the scope offers.
            let index = totusVisibleClearableIndices[indexPath.item]
            cell.textLabel?.text = clearables[index].clearable.label
            cell.textLabel?.numberOfLines = 0
            let control = ThemedSwitch()
            control.applyTheme(theme: currentTheme())
            control.onTintColor = currentTheme().colors.actionPrimary
            control.addTarget(self, action: #selector(switchValueChanged), for: .valueChanged)
            control.isOn = toggles[index]
            cell.accessoryView = control
            cell.selectionStyle = .none
            control.tag = index
            return cell
#else
            cell.textLabel?.text = clearables[indexPath.item].clearable.label
            cell.textLabel?.numberOfLines = 0
            let control = ThemedSwitch()
            control.applyTheme(theme: currentTheme())
            control.onTintColor = currentTheme().colors.actionPrimary
            control.addTarget(self, action: #selector(switchValueChanged), for: .valueChanged)
            control.isOn = toggles[indexPath.item]
            cell.accessoryView = control
            cell.selectionStyle = .none
            control.tag = indexPath.item
            return cell
#endif
        case .clearButton:
            guard let cell = cell as? ThemedCenteredTableViewCell else { return ThemedTableViewCell() }
            cell.setTitle(to: .SettingsClearPrivateDataClearButton)
            cell.setAccessibilities(
                traits: .button,
                identifier: AccessibilityIdentifiers.Settings.ClearData.clearPrivateDataSection)
            clearButton = cell
            return cell
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .browserDataTransfer:
            return browserDataTransferRows.count
        case .toggles:
#if TOTUS
            // TOTUS: those the scope offers.
            return totusVisibleClearableIndices.count
#else
            return clearables.count
#endif
        case .websiteData, .clearButton:
            return 1
        }
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch sections[indexPath.section] {
        case .clearButton:
            // Highlight the button only if it's enabled.
            return clearButtonEnabled
        case .websiteData, .browserDataTransfer:
            return true
        case .toggles:
            return false
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch sections[indexPath.section] {
        case .browserDataTransfer:
            browserDataTransferActions[browserDataTransferRows[indexPath.row]]?()
        case .websiteData:
#if TOTUS
            // TOTUS: starts with the profile chosen here, or the window's for all profiles.
            let view = WebsiteDataManagementViewController(windowUUID: windowUUID)
            if case .profile(let profileID) = totusScope {
                view.totusProfileID = profileID
            }
            navigationController?.pushViewController(view, animated: true)
#else
            let view = WebsiteDataManagementViewController(windowUUID: windowUUID)
            navigationController?.pushViewController(view, animated: true)
#endif
        case .clearButton:
            let alert: UIAlertController
            if self.toggles[historyClearableIndex] && profile.hasAccount() {
                alert = clearSyncedHistoryAlert(okayCallback: clearPrivateData)
            } else {
                alert = clearPrivateDataAlert(okayCallback: clearPrivateData)
            }
            present(alert, animated: true, completion: nil)
        case .toggles:
            break
        }
        tableView.deselectRow(at: indexPath, animated: false)
    }

    override func dequeueCellFor(indexPath: IndexPath) -> ThemedTableViewCell {
        guard sections[indexPath.section] == .clearButton else {
            return super.dequeueCellFor(indexPath: indexPath)
        }

        if let cell = tableView.dequeueReusableCell(
            withIdentifier: ThemedCenteredTableViewCell.cellIdentifier,
            for: indexPath) as? ThemedCenteredTableViewCell {
            return cell
        }
        return ThemedTableViewCell()
    }
    private func clearPrivateData(_ action: UIAlertAction) {
#if TOTUS
        // TOTUS: each chosen item is cleared for every profile in the scope.
        let profileIDs = totusScope.profiles(in: TotusProfileManager.shared.profiles).map(\.tabProfileID)
        totusVisibleClearableIndices
            .filter { toggles[$0] }
            .flatMap { index in
                TotusScopedClearables.clearables(doing: clearables[index].clearable,
                                                 forProfiles: profileIDs,
                                                 profile: profile,
                                                 tabManager: tabManager)
            }
            .map { $0.clear() }
            .allSucceed()
            .uponQueue(.main) { result in
                MainActor.assumeIsolated {
                    self.profile.prefs.setObject(self.toggles, forKey: Keys.keyTogglesPref.rawValue)
                    self.clearButtonEnabled = false
                }
            }
#else
        let toggles = self.toggles
        self.clearables
            .enumerated()
            .compactMap { (i, pair) in
                guard toggles[i] else { return nil }
                return pair.clearable.clear()
            }
            .allSucceed()
            .uponQueue(.main) { result in
                // FXIOS-13228 It should be safe to assumeIsolated here because of `.main` queue above
                MainActor.assumeIsolated {
                    self.profile.prefs.setObject(self.toggles, forKey: Keys.keyTogglesPref.rawValue)

                    // Disable the Clear Private Data button after it's clicked.
                    self.clearButtonEnabled = false
                }
            }
#endif
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let headerView = tableView.dequeueReusableHeaderFooterView(
                withIdentifier: ThemedTableSectionHeaderFooterView.cellIdentifier
            ) as? ThemedTableSectionHeaderFooterView
        else { return nil }

        switch sections[section] {
        case .browserDataTransfer:
            headerView.titleLabel.text = .BrowserDataTransfer.Settings.SectionTitle
        case .toggles:
            headerView.titleLabel.text = .SettingsClearPrivateDataSectionName
        case .websiteData, .clearButton:
            headerView.titleLabel.text = nil
        }
        return headerView
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let footerView = super.tableView(tableView, viewForFooterInSection: section) as? ThemedTableSectionHeaderFooterView
        footerView?.titleLabel.text = sections[section] == .browserDataTransfer
            ? String(format: .BrowserDataTransfer.Settings.SupportedDataFooter, AppName.shortName.rawValue)
            : nil
        footerView?.titleAlignment = .top
        return footerView
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return UITableView.automaticDimension
    }

    @objc
    private func switchValueChanged(_ toggle: UISwitch) {
        toggles[toggle.tag] = toggle.isOn

#if TOTUS
        // TOTUS: of those the scope offers.
        clearButtonEnabled = totusHasChosenClearables
#else
        // Dim the clear button if no clearables are selected.
        clearButtonEnabled = toggles.contains(true)
#endif

        profile.prefs.setObject(toggles, forKey: Keys.keyTogglesPref.rawValue)
    }

    private func clearPrivateDataAlert(okayCallback: @escaping (UIAlertAction) -> Void) -> UIAlertController {
#if TOTUS
        // TOTUS: names the profiles whose data is cleared.
        let profiles = String(format: TotusStrings.DataManagement.confirmProfiles,
                              totusScope.profileNames(in: TotusProfileManager.shared.profiles))
        let alert = UIAlertController(
            title: "",
            message: String.ClearPrivateDataAlertMessage + "\n\n" + profiles,
            preferredStyle: .alert
        )
#else
        let alert = UIAlertController(
            title: "",
            message: .ClearPrivateDataAlertMessage,
            preferredStyle: .alert
        )
#endif

        let noOption = UIAlertAction(
            title: .ClearPrivateDataAlertCancel,
            style: .default,
            handler: nil
        )

        let okayOption = UIAlertAction(
            title: .ClearPrivateDataAlertOk,
            style: .destructive,
            handler: okayCallback
        )

        alert.addAction(okayOption)
        alert.addAction(noOption)
        return alert
    }

    private func clearSyncedHistoryAlert(okayCallback: @escaping (UIAlertAction) -> Void) -> UIAlertController {
        let message: String = usesUpdatedSyncStrings
            ? .Settings.DataManagement.SyncedHistoryDeletionMessage
            : .ClearSyncedHistoryAlertMessage
        let deleteTitle: String = usesUpdatedSyncStrings
            ? .Settings.DataManagement.DeleteButtonTitle
            : .ClearSyncedHistoryAlertOk
        let alert = UIAlertController(
            title: "",
            message: message,
            preferredStyle: .alert
        )

        let noOption = UIAlertAction(
            title: .ClearSyncedHistoryAlertCancel,
            style: .default,
            handler: nil
        )

        let okayOption = UIAlertAction(
            title: deleteTitle,
            style: .destructive,
            handler: okayCallback
        )

        alert.addAction(okayOption)
        alert.addAction(noOption)
        return alert
    }
}

#if TOTUS
// TOTUS: the scope of Settings > Data Management. Data that all profiles share is offered only for all profiles.
extension ClearPrivateDataTableViewController {
    private var totusVisibleClearableIndices: [Int] {
        clearables.indices.filter {
            totusScope == .allProfiles || !TotusScopedClearables.isShared(clearables[$0].clearable)
        }
    }

    private var totusHasChosenClearables: Bool {
        totusVisibleClearableIndices.contains { toggles[$0] }
    }

    private func totusUpdateScopeHeader() {
        let profiles = TotusProfileManager.shared.profiles
        let profileChoices = profiles.map { listed in
            let scope = TotusDataScope.only(listed.tabProfileID)
            return TotusDataScopeHeaderView.Choice(title: TotusProfilesModel.displayName(of: listed),
                                                   isSelected: totusScope == scope) { [weak self] in
                self?.totusSelectScope(scope)
            }
        }
        let allProfiles = TotusDataScopeHeaderView.Choice(title: TotusStrings.DataManagement.allProfiles,
                                                          isSelected: totusScope == .allProfiles) { [weak self] in
            self?.totusSelectScope(.allProfiles)
        }
        totusScopeHeader?.configure(selection: totusScope.title(in: profiles), choices: profileChoices + [allProfiles])
    }

    private func totusSelectScope(_ scope: TotusDataScope) {
        totusScope = scope
        totusUpdateScopeHeader()
        tableView.reloadData()
        clearButtonEnabled = totusHasChosenClearables
    }
}
#endif
