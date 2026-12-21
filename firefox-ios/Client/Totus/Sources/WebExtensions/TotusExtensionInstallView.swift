// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI

/// Accessibility identifiers, which the UI tests use as well.
enum TotusExtensionInstallIdentifiers {
    static let add = "TotusExtensionInstall.Add"
    static let cancel = "TotusExtensionInstall.Cancel"
    static let done = "TotusExtensionInstall.Done"
    static let privateTabs = "TotusExtensionInstall.PrivateTabs"
    static let status = "TotusExtensionInstall.Status"
}

/// What adding or updating an extension means, for the person to confirm (M5).
struct TotusExtensionInstallView: View {
    private typealias Strings = TotusStrings.Extensions
    private typealias Identifiers = TotusExtensionInstallIdentifiers

    @ObservedObject var model: TotusExtensionInstallModel
    let onClose: @MainActor () -> Void

    var body: some View {
        NavigationStack {
            Form {
                content
            }
            .navigationTitle(model.updating == nil ? Strings.installTitle : Strings.updateTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(model.phase == .installing)
        .onDisappear { model.close() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .downloading:
            progress(Strings.downloading)
        case .checking:
            progress(Strings.checking)
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .accessibilityIdentifier(Identifiers.status)
            }
        case .installed:
            Section {
                Label(String(format: model.updating == nil ? Strings.added : Strings.updated, model.details?.name ?? ""),
                      systemImage: "checkmark.circle")
                    .accessibilityIdentifier(Identifiers.status)
            }
        case .upToDate:
            if let details = model.details {
                nameSection(details)
            }
            Section {
                Label(Strings.upToDate, systemImage: "checkmark.circle")
                    .accessibilityIdentifier(Identifiers.status)
            }
        case .ready, .installing:
            if let details = model.details {
                detailSections(details)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if model.phase != .installed && model.phase != .upToDate {
                Button(Strings.cancel, action: onClose)
                    .accessibilityIdentifier(Identifiers.cancel)
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if model.phase == .installed || model.phase == .upToDate {
                Button(Strings.done, action: onClose)
                    .accessibilityIdentifier(Identifiers.done)
            } else if model.phase == .installing {
                ProgressView()
                    .accessibilityLabel(Strings.installing)
            } else {
                Button(model.updating == nil ? Strings.add : Strings.update) { Task { await model.add() } }
                    .disabled(!model.canAdd)
                    .accessibilityIdentifier(Identifiers.add)
            }
        }
    }

    private func nameSection(_ details: TotusExtensionInstallModel.Details) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(details.name).font(.headline)
                Text(String(format: Strings.version, details.version))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func detailSections(_ details: TotusExtensionInstallModel.Details) -> some View {
        nameSection(details)
        if !details.notes.isEmpty {
            Section(Strings.notesHeader) {
                ForEach(details.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                }
            }
        }
        if !details.permissions.isEmpty {
            Section(Strings.permissionsHeader) {
                ForEach(details.permissions, id: \.self) { Text($0).font(.body.monospaced()) }
            }
        }
        if !details.sites.isEmpty {
            Section(Strings.sitesHeader) {
                ForEach(details.sites, id: \.self) { Text($0) }
            }
        }
        if details.canInstall && model.updating == nil {
            profileSection
        }
    }

    private var profileSection: some View {
        Section {
            ForEach(model.profiles) { profile in
                Toggle(profile.name, isOn: binding(for: profile.id))
            }
            Toggle(Strings.privateTabs, isOn: $model.runsInPrivateTabs)
                .accessibilityIdentifier(Identifiers.privateTabs)
        } header: {
            Text(Strings.profilesHeader)
        } footer: {
            Text(Strings.profilesFooter)
        }
        .disabled(model.phase == .installing)
    }

    private func binding(for profileID: UUID) -> Binding<Bool> {
        Binding(
            get: { model.selectedProfiles.contains(profileID) },
            set: { isOn in
                if isOn {
                    model.selectedProfiles.insert(profileID)
                } else {
                    model.selectedProfiles.remove(profileID)
                }
            }
        )
    }

    private func progress(_ text: String) -> some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(Identifiers.status)
        }
    }
}
