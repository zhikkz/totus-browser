// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum TotusProfilesIdentifiers {
    static let setting = "TotusProfiles.Setting"
    static let list = "TotusProfiles.List"
    static let add = "TotusProfiles.Add"
    static let more = "TotusProfiles.More"
    static let exportButton = "TotusProfiles.ExportButton"
    static let exportCookies = "TotusProfiles.ExportCookies"
    static let name = "TotusProfiles.Name"
    static let note = "TotusProfiles.Note"
    static let usesProxy = "TotusProfiles.UsesProxy"
    static let fraudWarning = "TotusProfiles.FraudWarning"
    static let webRTC = "TotusProfiles.WebRTC"
    static let bookmarks = "TotusProfiles.Bookmarks"
    static let proxyType = "TotusProfiles.ProxyType"
    static let server = "TotusProfiles.Server"
    static let port = "TotusProfiles.Port"
    static let username = "TotusProfiles.Username"
    static let password = "TotusProfiles.Password"
    static let save = "TotusProfiles.Save"
    static let cancel = "TotusProfiles.Cancel"
    static let deleteConfirm = "TotusProfiles.DeleteConfirm"

    static func row(_ profile: TotusProfile) -> String {
        "TotusProfiles.Row." + TotusProfilesModel.displayName(of: profile)
    }

    static func openNewTab(_ profile: TotusProfile) -> String {
        "TotusProfiles.OpenNewTab." + TotusProfilesModel.displayName(of: profile)
    }
}

/// Settings > Profiles, with an add button in its navigation bar.
final class TotusProfilesViewController: UIHostingController<TotusProfilesView> {
    init(model: TotusProfilesModel) {
        super.init(rootView: TotusProfilesView(model: model))
        title = TotusStrings.Profiles.title
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak model] _ in model?.add() })
        add.accessibilityLabel = TotusStrings.Profiles.add
        add.accessibilityIdentifier = TotusProfilesIdentifiers.add
        let export = UIAction(title: TotusStrings.Profiles.Export.action,
                              image: UIImage(systemName: "square.and.arrow.up")) { [weak model] _ in
            model?.startExport()
        }
        let importFile = UIAction(title: TotusStrings.Profiles.Import.action,
                                  image: UIImage(systemName: "square.and.arrow.down")) { [weak model] _ in
            model?.startImport()
        }
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"),
                                   menu: UIMenu(children: [export, importFile]))
        more.accessibilityLabel = TotusStrings.Profiles.more
        more.accessibilityIdentifier = TotusProfilesIdentifiers.more
        navigationItem.rightBarButtonItems = [add, more]
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct TotusProfilesView: View {
    @ObservedObject var model: TotusProfilesModel

    var body: some View {
        typealias Strings = TotusStrings.Profiles
        return List {
            Section {
                ForEach(model.profiles) { profile in
                    TotusProfileRow(profile: profile,
                                    edit: { model.edit(profile) },
                                    openNewTab: { model.openNewTab(in: profile) })
                        .swipeActions(edge: .trailing) { actions(for: profile) }
                        .contextMenu {
                            Button(Strings.openNewTab, systemImage: "plus.square.on.square") {
                                model.openNewTab(in: profile)
                            }
                            Button(Strings.openSelfCheck, systemImage: "checkmark.shield") {
                                model.openSelfCheck(in: profile)
                            }
                            actions(for: profile)
                        }
                }
            } footer: {
                Text(Strings.footer)
            }
        }
        .accessibilityIdentifier(TotusProfilesIdentifiers.list)
        .sheet(item: $model.editing) { draft in
            NavigationStack {
                TotusProfileEditorView(model: model, draft: draft)
            }
        }
        .alert(deleteTitle, isPresented: isDeleting, presenting: model.removal) { removal in
            Button(Strings.deleteConfirm, role: .destructive) {
                Task { await model.remove(removal.profile) }
            }
            .accessibilityIdentifier(TotusProfilesIdentifiers.deleteConfirm)
            Button(Strings.cancel, role: .cancel) {}
        } message: { removal in
            Text(TotusProfilesModel.removalMessage(for: removal))
        }
        .alert(model.failure ?? "", isPresented: isFailing) {
            Button(Strings.ok) {}
        }
        .sheet(item: $model.exporting) { options in
            NavigationStack {
                TotusProfileExportView(model: model, options: options)
            }
        }
        .fileImporter(isPresented: $model.isImporting, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.importFile(at: url) }
        }
        .alert(Strings.Import.doneTitle, isPresented: isShowingImportMessage) {
            Button(Strings.ok) {}
        } message: {
            Text(model.importMessage ?? "")
        }
    }

    @ViewBuilder
    private func actions(for profile: TotusProfile) -> some View {
        if !profile.isDefault {
            Button(TotusStrings.Profiles.delete, systemImage: "trash", role: .destructive) {
                Task { await model.askToRemove(profile) }
            }
        }
        Button(TotusStrings.Profiles.duplicate, systemImage: "plus.square.on.square.fill") {
            Task { await model.duplicate(profile) }
        }
    }

    private var deleteTitle: String {
        let name = model.removal.map { TotusProfilesModel.displayName(of: $0.profile) } ?? ""
        return String(format: TotusStrings.Profiles.deleteTitle, name)
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { model.removal != nil }, set: { if !$0 { model.removal = nil } })
    }

    /// Failures while the editor or the export sheet is open show there.
    private var isFailing: Binding<Bool> {
        Binding(get: { model.failure != nil && model.editing == nil && model.exporting == nil },
                set: { if !$0 { model.failure = nil } })
    }

    private var isShowingImportMessage: Binding<Bool> {
        Binding(get: { model.importMessage != nil }, set: { if !$0 { model.importMessage = nil } })
    }
}

private struct TotusProfileExportView: View {
    @ObservedObject var model: TotusProfilesModel
    @State var options: TotusProfileExportOptions
    @State private var isPreparing = false

    var body: some View {
        typealias Strings = TotusStrings.Profiles.Export
        return Form {
            Section {
                ForEach(model.profiles) { profile in
                    Toggle(isOn: isSelected(profile)) {
                        Label {
                            Text(verbatim: TotusProfilesModel.displayName(of: profile))
                        } icon: {
                            TotusProfileColorDot(color: profile.color, size: 14)
                        }
                    }
                }
            } header: {
                Text(Strings.profiles)
            } footer: {
                Text(Strings.footer)
            }
            Section {
                Toggle(Strings.cookies, isOn: $options.includesCookies)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.exportCookies)
            } footer: {
                Text(Strings.cookiesFooter)
            }
        }
        .navigationTitle(Strings.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .fileExporter(isPresented: isSaving,
                      document: model.exportDocument,
                      contentType: .json,
                      defaultFilename: "totus-profiles") { result in
            model.exportDidFinish(result)
        }
        .alert(model.failure ?? "", isPresented: isFailing) {
            Button(TotusStrings.Profiles.ok) {}
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(TotusStrings.Profiles.cancel) { model.exporting = nil }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(TotusStrings.Profiles.Export.button) {
                isPreparing = true
                Task {
                    await model.export(options)
                    isPreparing = false
                }
            }
            .disabled(options.profileIDs.isEmpty || isPreparing)
            .accessibilityIdentifier(TotusProfilesIdentifiers.exportButton)
        }
    }

    private func isSelected(_ profile: TotusProfile) -> Binding<Bool> {
        Binding(get: { options.profileIDs.contains(profile.id) },
                set: { isOn in
                    if isOn {
                        options.profileIDs.insert(profile.id)
                    } else {
                        options.profileIDs.remove(profile.id)
                    }
                })
    }

    private var isSaving: Binding<Bool> {
        Binding(get: { model.exportDocument != nil }, set: { if !$0 { model.exportWasCancelled() } })
    }

    private var isFailing: Binding<Bool> {
        Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
    }
}

private struct TotusProfileRow: View {
    let profile: TotusProfile
    let edit: () -> Void
    let openNewTab: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: edit) {
                HStack(spacing: 12) {
                    TotusProfileColorDot(color: profile.color, size: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TotusProfilesModel.displayName(of: profile))
                            .foregroundStyle(.primary)
                        Text(verbatim: TotusProfilesModel.proxySummary(of: profile))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if !profile.note.isEmpty {
                            Text(verbatim: profile.note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(TotusProfilesIdentifiers.row(profile))
            Button(action: openNewTab) {
                Image(systemName: "plus.square.on.square")
                    .accessibilityLabel(TotusStrings.Profiles.openNewTab)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(TotusProfilesIdentifiers.openNewTab(profile))
        }
    }
}

private struct TotusProfileColorDot: View {
    let color: TotusProfileColor
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(color.color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct TotusProfileEditorView: View {
    @ObservedObject var model: TotusProfilesModel
    @State var draft: TotusProfileDraft
    @State private var isSaving = false

    var body: some View {
        typealias Strings = TotusStrings.Profiles
        return Form {
            nameSection
            Section(Strings.color) {
                TotusProfileColorPicker(selection: $draft.color)
            }
            TotusProxySection(draft: $draft)
            if !draft.isDefault {
                Section {
                    Picker(Strings.bookmarks, selection: $draft.sharesBookmarks) {
                        Text(Strings.bookmarksSeparate).tag(false)
                        Text(Strings.bookmarksShared).tag(true)
                    }
                    .accessibilityIdentifier(TotusProfilesIdentifiers.bookmarks)
                } footer: {
                    Text(Strings.bookmarksFooter)
                }
            }
            Section {
                Toggle(Strings.fraudWarning, isOn: $draft.warnsOfFraudulentWebsites)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.fraudWarning)
            } footer: {
                Text(Strings.fraudWarningFooter)
            }
            TotusWebRTCSection(draft: $draft)
            if model.offersFingerprint, !draft.isDefault {
                TotusFingerprintSection(draft: $draft, new: model.newFingerprint)
            }
        }
        .navigationTitle(draft.isNew ? Strings.add : Strings.edit)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(Strings.cancel) { model.editing = nil }
                    .accessibilityIdentifier(TotusProfilesIdentifiers.cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(Strings.save, action: save)
                    .disabled(!draft.isValid || isSaving)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.save)
            }
        }
        .interactiveDismissDisabled(isSaving)
        .alert(model.failure ?? "", isPresented: isFailing) {
            Button(Strings.ok) {}
        }
    }

    private var nameSection: some View {
        typealias Strings = TotusStrings.Profiles
        return Section {
            TextField(draft.isDefault ? Strings.defaultName : Strings.name, text: $draft.name)
                .accessibilityIdentifier(TotusProfilesIdentifiers.name)
            TextField(Strings.note, text: $draft.note, axis: .vertical)
                .lineLimit(1...4)
                .accessibilityIdentifier(TotusProfilesIdentifiers.note)
        } footer: {
            if draft.problems.contains(.missingName), !draft.name.isEmpty {
                Text(Strings.invalidName).foregroundStyle(.red)
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            await model.save(draft)
            isSaving = false
        }
    }

    private var isFailing: Binding<Bool> {
        Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
    }
}

/// WebRTC connects around a proxy, so with one it is always off and the profile's own setting waits.
private struct TotusWebRTCSection: View {
    @Binding var draft: TotusProfileDraft

    var body: some View {
        typealias Strings = TotusStrings.Profiles
        return Section {
            if draft.usesProxy {
                LabeledContent(Strings.webRTC, value: Strings.webRTCOffWithProxy)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.webRTC)
            } else {
                Toggle(Strings.webRTC, isOn: allowsWebRTC)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.webRTC)
            }
        } footer: {
            Text(Strings.webRTCFooter)
        }
    }

    private var allowsWebRTC: Binding<Bool> {
        Binding(get: { draft.webRTC == .allowed }, set: { draft.webRTC = $0 ? .allowed : .off })
    }
}

private struct TotusProxySection: View {
    @Binding var draft: TotusProfileDraft

    var body: some View {
        typealias Strings = TotusStrings.Profiles
        return Section {
            Toggle(Strings.usesProxy, isOn: $draft.usesProxy.animation())
                .accessibilityIdentifier(TotusProfilesIdentifiers.usesProxy)
            if draft.usesProxy {
                Picker(Strings.proxyType, selection: $draft.proxyKind) {
                    ForEach(TotusProxySettings.Kind.allCases, id: \.self) { kind in
                        Text(verbatim: kind.displayName).tag(kind)
                    }
                }
                .accessibilityIdentifier(TotusProfilesIdentifiers.proxyType)
                TotusPlainTextField(title: Strings.server, text: $draft.host, keyboard: .URL)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.server)
                TotusPlainTextField(title: Strings.port, text: $draft.port, keyboard: .numberPad)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.port)
                TotusPlainTextField(title: Strings.username, text: $draft.username, keyboard: .asciiCapable)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.username)
                SecureField(Strings.password, text: $draft.password)
                    .accessibilityIdentifier(TotusProfilesIdentifiers.password)
            }
        } header: {
            Text(Strings.proxy)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(problemMessages, id: \.self) { Text($0).foregroundStyle(.red) }
                Text(Strings.proxyFooter)
            }
        }
    }

    /// An empty server and port only disable Save.
    private var problemMessages: [String] {
        guard draft.usesProxy else { return [] }
        return draft.problems.compactMap { problem in
            switch problem {
            case .missingName: return nil
            case .invalidServer:
                return draft.host.isEmpty && draft.port.isEmpty ? nil : TotusStrings.Profiles.invalidServer
            case .passwordWithoutUsername: return TotusStrings.Profiles.passwordWithoutUsername
            case .credentialTooLong: return TotusStrings.Profiles.credentialTooLong
            case .invalidLocation: return nil
            }
        }
    }
}

private struct TotusPlainTextField: View {
    let title: String
    @Binding var text: String
    let keyboard: UIKeyboardType

    var body: some View {
        TextField(title, text: $text)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

private struct TotusProfileColorPicker: View {
    @Binding var selection: TotusProfileColor

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(TotusProfileColor.allCases, id: \.self) { color in
                    Button {
                        selection = color
                    } label: {
                        TotusProfileColorDot(color: color, size: 28)
                            .overlay {
                                if color == selection {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.bold())
                                        .foregroundStyle(.white)
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.accessibilityName)
                    .accessibilityAddTraits(color == selection ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

extension TotusProfileColor {
    var color: Color {
        switch self {
        case .blue: return .blue
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        case .purple: return .purple
        case .pink: return .pink
        case .teal: return .teal
        case .yellow: return .yellow
        case .gray: return .gray
        }
    }

    var accessibilityName: String {
        typealias Names = TotusStrings.Profiles.Colors
        switch self {
        case .blue: return Names.blue
        case .green: return Names.green
        case .orange: return Names.orange
        case .red: return Names.red
        case .purple: return Names.purple
        case .pink: return Names.pink
        case .teal: return Names.teal
        case .yellow: return Names.yellow
        case .gray: return Names.gray
        }
    }
}
