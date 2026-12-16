// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum TotusExtensionsIdentifiers {
    static let setting = "TotusExtensions.Setting"
    static let list = "TotusExtensions.List"
    static let installFromFile = "TotusExtensions.InstallFromFile"
    static let enabled = "TotusExtensions.Enabled"
    static let privateTabs = "TotusExtensions.PrivateTabs"
    static let remove = "TotusExtensions.Remove"
    static let removeConfirm = "TotusExtensions.RemoveConfirm"
    static let options = "TotusExtensions.Options"
    static let checkForUpdate = "TotusExtensions.CheckForUpdate"
}

/// The Settings row that opens the extensions page.
final class TotusExtensionsSetting: Setting {
    private let makeModel: @MainActor () -> TotusExtensionsModel

    override var accessoryView: UIImageView? {
        guard let theme else { return nil }
        return SettingDisclosureUtility.buildDisclosureIndicator(theme: theme)
    }

    override var style: UITableViewCell.CellStyle { .value1 }

    override var status: NSAttributedString? {
        NSAttributedString(string: String(TotusExtensionRuntime.shared.list.extensions.count))
    }

    override var accessibilityIdentifier: String? { TotusExtensionsIdentifiers.setting }

    init(theme: Theme, makeModel: @escaping @MainActor () -> TotusExtensionsModel) {
        self.makeModel = makeModel
        super.init(title: NSAttributedString(string: TotusStrings.Extensions.settingsTitle,
                                             attributes: [.foregroundColor: theme.colors.textPrimary]))
    }

    override func onClick(_ navigationController: UINavigationController?) {
        let controller = UIHostingController(rootView: TotusExtensionsView(model: makeModel()))
        controller.title = TotusStrings.Extensions.settingsTitle
        navigationController?.pushViewController(controller, animated: true)
    }
}

extension AppSettingsTableViewController {
    /// Settings > Extensions, while extensions run. A new extension runs in the window's current profile, and an
    /// update check goes through that profile's network settings, without cookies.
    func totusExtensionSettings() -> [SettingSection] {
        guard TotusExtensionRuntime.shared.isRunning else { return [] }
        let manager = TotusProfileManager.shared
        let window = tabManager?.windowUUID
        let setting = TotusExtensionsSetting(theme: currentTheme()) { [weak self] in
            let tabProfileID = window.flatMap { manager.currentProfileID(in: $0) }
            let context = TotusTabRequestContext(profileID: tabProfileID,
                                                 isPrivate: false,
                                                 cookieStore: nil,
                                                 userAgent: .standard,
                                                 page: nil)
            return TotusExtensionsModel(
                profiles: manager.profiles.map {
                    TotusExtensionInstallModel.ProfileChoice(id: $0.id, name: TotusProfilesModel.displayName(of: $0))
                },
                currentProfile: tabProfileID ?? TotusProfile.defaultID,
                fetch: { try await TotusTabRequests.shared.data(for: $0, context: context) },
                openPage: { [weak self] url, profileID in self?.totusOpenExtensionPage(url, inProfile: profileID) }
            )
        }
        return [SettingSection(children: [setting])]
    }

    private func totusOpenExtensionPage(_ url: URL, inProfile profileID: UUID) {
        let tabProfileID = TotusProfileManager.shared.profiles.first { $0.id == profileID }?.tabProfileID
        tabManager?.totusOpenNewTab(inProfile: tabProfileID, request: URLRequest(url: url))
        settingsDelegate?.didFinish()
    }
}

struct TotusExtensionsView: View {
    private typealias Strings = TotusStrings.Extensions

    /// The packages the file picker offers: zip archives, and Chrome and Firefox packages.
    static let packageTypes: [UTType] = [.zip] + ["crx", "xpi"].compactMap { UTType(filenameExtension: $0) }

    @ObservedObject var model: TotusExtensionsModel
    @State private var selection: UUID?

    var body: some View {
        List {
            Section {
                if model.extensions.isEmpty {
                    Text(Strings.settingsEmpty)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.extensions) { installed in
                    Button {
                        selection = installed.id
                    } label: {
                        row(for: installed)
                    }
                    .foregroundStyle(.primary)
                }
            }
            Section {
                Button(Strings.settingsInstallFromFile) { model.startImport() }
                    .accessibilityIdentifier(TotusExtensionsIdentifiers.installFromFile)
            }
        }
        .accessibilityIdentifier(TotusExtensionsIdentifiers.list)
        .onAppear { model.refresh() }
        .fileImporter(isPresented: $model.isImporting, allowedContentTypes: Self.packageTypes) { result in
            guard case .success(let url) = result else { return }
            Task { await model.importFile(at: url) }
        }
        .sheet(isPresented: isInstalling, onDismiss: { model.installClosed() }) {
            if let install = model.install {
                TotusExtensionInstallView(model: install) { model.installClosed() }
            }
        }
        .sheet(isPresented: isShowingDetail) {
            if let selection {
                NavigationStack {
                    TotusExtensionDetailView(model: model, id: selection) { self.selection = nil }
                }
                .sheet(isPresented: isUpdating, onDismiss: { model.updateClosed() }) {
                    if let update = model.update {
                        TotusExtensionInstallView(model: update) { model.updateClosed() }
                    }
                }
            }
        }
        .alert(model.failure ?? "", isPresented: isFailing) {
            Button(TotusStrings.Profiles.ok) {}
        }
    }

    private func row(for installed: TotusInstalledExtension) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(installed.name)
            Text(model.summary(of: installed))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if model.loadError(of: installed.id) != nil {
                Text(Strings.settingsLoadFailed)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var isInstalling: Binding<Bool> {
        Binding(get: { model.install != nil }, set: { if !$0 { model.installClosed() } })
    }

    private var isUpdating: Binding<Bool> {
        Binding(get: { model.update != nil }, set: { if !$0 { model.updateClosed() } })
    }

    private var isShowingDetail: Binding<Bool> {
        Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })
    }

    private var isFailing: Binding<Bool> {
        Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
    }
}

/// One extension: on or off, the profiles it runs in, private tabs, what it was granted, and removing it.
struct TotusExtensionDetailView: View {
    private typealias Strings = TotusStrings.Extensions

    @ObservedObject var model: TotusExtensionsModel
    let id: UUID
    let onClose: @MainActor () -> Void
    @State private var isConfirmingRemoval = false

    var body: some View {
        Group {
            if let installed = model.installed(withID: id) {
                form(for: installed)
            } else {
                Color.clear.onAppear { onClose() }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Strings.done) { onClose() }
            }
        }
    }

    private func form(for installed: TotusInstalledExtension) -> some View {
        Form {
            aboutSection(for: installed)
            profilesSection(for: installed)
            grantsSection(Strings.permissionsHeader, installed.grantedPermissions, footer: nil) { permission in
                await model.revokePermission(permission, for: id)
            }
            grantsSection(Strings.sitesHeader, model.sites(of: installed), footer: Strings.settingsGrantsFooter) { site in
                await model.revokeSite(site, for: id)
            }
            updateSection
            Section {
                Button(Strings.settingsRemove, role: .destructive) { isConfirmingRemoval = true }
                    .accessibilityIdentifier(TotusExtensionsIdentifiers.remove)
            }
        }
        .disabled(model.isSaving)
        .navigationTitle(installed.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(String(format: Strings.settingsRemoveTitle, installed.name),
                            isPresented: $isConfirmingRemoval,
                            titleVisibility: .visible) {
            Button(Strings.settingsRemove, role: .destructive) {
                Task {
                    await model.remove(id)
                    onClose()
                }
            }
            .accessibilityIdentifier(TotusExtensionsIdentifiers.removeConfirm)
        } message: {
            Text(Strings.settingsRemoveMessage)
        }
    }

    private func aboutSection(for installed: TotusInstalledExtension) -> some View {
        Section {
            Toggle(Strings.settingsEnabled, isOn: binding(installed.isEnabled) { isOn in
                await model.setEnabled(isOn, for: id)
            })
            .accessibilityIdentifier(TotusExtensionsIdentifiers.enabled)
            LabeledContent(
                String(format: Strings.version, installed.version),
                value: String.localizedStringWithFormat(Strings.settingsManifestVersion, installed.manifestVersion)
            )
            if model.loadError(of: id) != nil {
                Text(Strings.settingsLoadFailed)
                    .foregroundStyle(.red)
            }
            if model.optionsProfile(of: id) != nil {
                Button(Strings.settingsOptions) { model.openOptionsPage(of: id) }
                    .accessibilityIdentifier(TotusExtensionsIdentifiers.options)
            }
        }
    }

    @ViewBuilder private var updateSection: some View {
        if model.canCheckForUpdate(id) {
            Section {
                Button(Strings.settingsCheckForUpdate) { Task { await model.checkForUpdate(of: id) } }
                    .accessibilityIdentifier(TotusExtensionsIdentifiers.checkForUpdate)
            } footer: {
                Text(Strings.settingsUpdateFooter)
            }
        }
    }

    private func profilesSection(for installed: TotusInstalledExtension) -> some View {
        Section {
            ForEach(model.profiles) { profile in
                Toggle(profile.name, isOn: binding(installed.profileIDs.contains(profile.id)) { runs in
                    await model.setRuns(runs, inProfile: profile.id, for: id)
                })
            }
            Toggle(Strings.privateTabs, isOn: binding(installed.runsInPrivateTabs) { runs in
                await model.setRunsInPrivateTabs(runs, for: id)
            })
            .accessibilityIdentifier(TotusExtensionsIdentifiers.privateTabs)
        } header: {
            Text(Strings.profilesHeader)
        } footer: {
            Text(Strings.profilesFooter)
        }
        .disabled(!installed.isEnabled)
    }

    /// What it was granted, each with a button that takes it back.
    @ViewBuilder
    private func grantsSection(_ title: String,
                               _ items: [String],
                               footer: String?,
                               revoke: @escaping @MainActor (String) async -> Void) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items, id: \.self) { item in
                    HStack {
                        Text(item)
                        Spacer()
                        Button(Strings.settingsRevoke, role: .destructive) { Task { await revoke(item) } }
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text(title)
            } footer: {
                if let footer {
                    Text(footer)
                }
            }
        }
    }

    /// A toggle's value is the saved one; flipping it saves the change.
    private func binding(_ value: Bool, change: @escaping @MainActor (Bool) async -> Void) -> Binding<Bool> {
        Binding(get: { value }, set: { newValue in Task { await change(newValue) } })
    }
}
