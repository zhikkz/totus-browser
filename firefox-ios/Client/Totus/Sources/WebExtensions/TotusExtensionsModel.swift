// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Foundation

/// Settings > Extensions (M5): what is installed, whether it is on, where it runs, what it was granted, its options
/// page, updates, and removing it. Installing from a file and updating open the install sheet.
@MainActor
final class TotusExtensionsModel: ObservableObject {
    @Published private(set) var extensions: [TotusInstalledExtension] = []
    @Published private(set) var isSaving = false
    @Published var failure: String?
    @Published var isImporting = false
    @Published var install: TotusExtensionInstallModel?
    @Published var update: TotusExtensionInstallModel?
    let profiles: [TotusExtensionInstallModel.ProfileChoice]

    private let runtime: TotusExtensionRuntime
    private let currentProfile: UUID
    private let fetch: TotusExtensionDownload.Fetch
    private let openPage: @MainActor (URL, UUID) -> Void
    private let makeInstaller: @MainActor () -> TotusExtensionInstaller

    /// `currentProfile` is the one a new extension runs in unless the person picks others, and the options page
    /// opens in when the extension runs there. `fetch` sends the requests of an update check. `openPage` opens an
    /// address in a new tab of a profile.
    init(runtime: TotusExtensionRuntime = .shared,
         profiles: [TotusExtensionInstallModel.ProfileChoice],
         currentProfile: UUID,
         fetch: @escaping TotusExtensionDownload.Fetch,
         openPage: @escaping @MainActor (URL, UUID) -> Void,
         makeInstaller: @escaping @MainActor () -> TotusExtensionInstaller = { TotusExtensionInstaller() }) {
        self.runtime = runtime
        self.profiles = profiles
        self.currentProfile = currentProfile
        self.fetch = fetch
        self.openPage = openPage
        self.makeInstaller = makeInstaller
        refresh()
    }

    func refresh() {
        extensions = runtime.list.extensions.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func installed(withID id: UUID) -> TotusInstalledExtension? {
        extensions.first { $0.id == id }
    }

    /// Why the extension could not be loaded, if it could not.
    func loadError(of id: UUID) -> String? {
        runtime.loadErrors[id]
    }

    /// Off, nowhere, or the names of the profiles it runs in.
    func summary(of installed: TotusInstalledExtension) -> String {
        guard installed.isEnabled else { return TotusStrings.Extensions.settingsOff }
        let names = profiles.filter { installed.profileIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? TotusStrings.Extensions.settingsNoProfiles : names.joined(separator: ", ")
    }

    /// The sites it was granted, as the install sheet lists them.
    func sites(of installed: TotusInstalledExtension) -> [String] {
        TotusExtensionInstallModel.Details.sites(of: installed.grantedHostPatterns)
    }

    func setEnabled(_ isEnabled: Bool, for id: UUID) async {
        await change(id) { $0.isEnabled = isEnabled }
    }

    func setRuns(_ runs: Bool, inProfile profileID: UUID, for id: UUID) async {
        await change(id) { installed in
            if runs {
                installed.profileIDs.insert(profileID)
            } else {
                installed.profileIDs.remove(profileID)
            }
        }
    }

    func setRunsInPrivateTabs(_ runs: Bool, for id: UUID) async {
        await change(id) { $0.runsInPrivateTabs = runs }
    }

    func revokePermission(_ permission: String, for id: UUID) async {
        await change(id) { $0.grantedPermissions.removeAll { $0 == permission } }
    }

    /// Takes back the patterns shown as `site`, as `sites(of:)` lists them.
    func revokeSite(_ site: String, for id: UUID) async {
        await change(id) { installed in
            installed.grantedHostPatterns.removeAll { TotusExtensionInstallModel.Details.sites(of: [$0]) == [site] }
        }
    }

    /// The profile its options page opens in: the current one if it runs there, otherwise the first it runs in.
    func optionsProfile(of id: UUID) -> UUID? {
        guard let installed = installed(withID: id), runtime.optionsPageURL(of: id) != nil else { return nil }
        if installed.runs(inProfile: currentProfile) { return currentProfile }
        return profiles.first { installed.runs(inProfile: $0.id) }?.id
    }

    func openOptionsPage(of id: UUID) {
        guard let profileID = optionsProfile(of: id), let url = runtime.optionsPageURL(of: id) else { return }
        openPage(url, profileID)
    }

    /// Whether it came from a store, which can have a newer version.
    func canCheckForUpdate(_ id: UUID) -> Bool {
        installed(withID: id).flatMap { TotusExtensionStoreLink(source: $0.source, storeID: $0.storeID) } != nil
    }

    /// Fetches the store's current version and shows the update sheet for it.
    func checkForUpdate(of id: UUID) async {
        guard let installed = installed(withID: id),
              let link = TotusExtensionStoreLink(source: installed.source, storeID: installed.storeID) else { return }
        let model = TotusExtensionInstallModel(installer: makeInstaller(), updating: installed)
        update = model
        await model.load(source: link.source, storeID: link.storeID) { [fetch] in
            try await TotusExtensionDownload.package(for: link, fetch: fetch)
        }
    }

    /// The update sheet closed: an update shows in the list.
    func updateClosed() {
        update?.close()
        update = nil
        refresh()
    }

    /// Removes it, with what it stored in every profile.
    func remove(_ id: UUID) async {
        guard !isSaving else { return }
        isSaving = true
        defer {
            isSaving = false
            refresh()
        }
        do {
            try await runtime.remove(id, storedInProfiles: Set(profiles.map(\.id)))
        } catch {
            failure = TotusStrings.Extensions.settingsSaveFailed
        }
    }

    func startImport() {
        isImporting = true
    }

    /// Reads the package the person picked and shows the install sheet for it.
    func importFile(at url: URL) async {
        let model = TotusExtensionInstallModel(installer: makeInstaller(),
                                               profiles: profiles,
                                               selectedProfile: currentProfile)
        install = model
        await model.load(source: .file, storeID: nil) {
            try Self.read(url)
        }
    }

    /// The install sheet closed: what it added shows in the list.
    func installClosed() {
        install?.close()
        install = nil
        refresh()
    }

    /// The package the person picked, unless it is larger than `maxSize` bytes.
    static func read(_ url: URL, maxSize: Int = TotusExtensionDownload.maxPackageSize) throws -> Data {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing { url.stopAccessingSecurityScopedResource() }
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxSize else { throw TotusExtensionDownload.Error.tooLarge }
        return try Data(contentsOf: url)
    }

    private func change(_ id: UUID, _ edit: (inout TotusInstalledExtension) -> Void) async {
        guard !isSaving, var changed = runtime.list.installed(withID: id) else { return }
        edit(&changed)
        isSaving = true
        defer {
            isSaving = false
            refresh()
        }
        do {
            try await runtime.update(changed)
        } catch {
            failure = TotusStrings.Extensions.settingsSaveFailed
        }
    }
}
