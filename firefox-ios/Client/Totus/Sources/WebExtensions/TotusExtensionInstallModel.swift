// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Foundation

/// The install sheet (M5): the package is fetched and checked, what it asks for is listed, and it is added to the
/// profiles the person picks once they tap Add. Closing the sheet before that adds nothing. Updating an installed
/// extension uses the same sheet without the choice of profiles.
@MainActor
final class TotusExtensionInstallModel: ObservableObject {
    enum Phase: Equatable {
        case downloading
        case checking
        case ready
        case installing
        case installed
        /// The version found is the one installed.
        case upToDate
        case failed(String)
    }

    struct Details: Equatable {
        let name: String
        let version: String
        let permissions: [String]
        let sites: [String]
        let notes: [String]
        let canInstall: Bool
    }

    struct ProfileChoice: Equatable, Identifiable {
        let id: UUID
        let name: String
    }

    @Published private(set) var phase = Phase.downloading
    @Published private(set) var details: Details?
    @Published var selectedProfiles: Set<UUID>
    @Published var runsInPrivateTabs = false
    let profiles: [ProfileChoice]
    /// The installed extension the package would update, or nil to install a new one.
    let updating: TotusInstalledExtension?

    private let installer: TotusExtensionInstaller
    private var draft: TotusExtensionDraft?
    private var isClosed = false

    init(installer: TotusExtensionInstaller, profiles: [ProfileChoice], selectedProfile: UUID) {
        self.installer = installer
        self.profiles = profiles
        updating = nil
        selectedProfiles = profiles.contains { $0.id == selectedProfile } ? [selectedProfile] : []
    }

    init(installer: TotusExtensionInstaller, updating installed: TotusInstalledExtension) {
        self.installer = installer
        profiles = []
        updating = installed
        selectedProfiles = installed.profileIDs
        runsInPrivateTabs = installed.runsInPrivateTabs
    }

    var canAdd: Bool {
        phase == .ready && details?.canInstall == true && (updating != nil || !selectedProfiles.isEmpty)
    }

    func load(source: TotusInstalledExtension.Source,
              storeID: String?,
              package: @MainActor () async throws -> Data) async {
        phase = .downloading
        let data: Data
        do {
            data = try await package()
        } catch {
            phase = .failed(Self.message(for: error))
            return
        }
        guard !isClosed else { return }
        phase = .checking
        do {
            let draft = try await installer.prepare(package: data, source: source, storeID: storeID)
            guard !isClosed else {
                installer.discard(draft)
                return
            }
            details = Details(draft: draft)
            if draft.version == updating?.version {
                installer.discard(draft)
                phase = .upToDate
                return
            }
            self.draft = draft
            phase = .ready
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    func add() async {
        guard canAdd, let draft else { return }
        phase = .installing
        do {
            if let updating {
                try await installer.update(updating, with: draft)
            } else {
                try await installer.install(draft, inProfiles: selectedProfiles, runsInPrivateTabs: runsInPrivateTabs)
            }
            self.draft = nil
            phase = .installed
        } catch {
            phase = .failed(updating == nil ? TotusStrings.Extensions.installFailed : TotusStrings.Extensions.updateFailed)
        }
    }

    /// Drops what was unpacked unless it was added; a package still on its way is dropped when it arrives.
    func close() {
        isClosed = true
        guard let draft else { return }
        installer.discard(draft)
        self.draft = nil
    }

    static func message(for error: Error) -> String {
        if let error = error as? TotusExtensionDownload.Error {
            switch error {
            case .failed: return TotusStrings.Extensions.downloadFailed
            case .tooLarge: return TotusStrings.Extensions.tooLarge
            case .checksumMismatch: return TotusStrings.Extensions.checksumMismatch
            case .nothingOffered: return TotusStrings.Extensions.nothingOffered
            }
        }
        if error is URLError || error is TotusFirefoxAddonFile.Error {
            return TotusStrings.Extensions.downloadFailed
        }
        if error as? TotusZipArchive.Error == .tooLarge {
            return TotusStrings.Extensions.tooLarge
        }
        return TotusStrings.Extensions.unreadable
    }
}

extension TotusExtensionInstallModel.Details {
    static let allSitesPatterns: Set<String> = ["<all_urls>", "*://*/*"]

    init(draft: TotusExtensionDraft) {
        name = draft.name
        version = draft.version
        permissions = draft.permissions
        sites = Self.sites(of: draft.hostPatterns)
        notes = draft.compatibility.notes.map(TotusExtensionCompatibility.text(of:))
        canInstall = draft.compatibility.canInstall
    }

    /// The patterns as the person reads them, sorted: those of every site as one line.
    static func sites(of patterns: some Sequence<String>) -> [String] {
        var seen = Set<String>()
        return patterns
            .map { allSitesPatterns.contains($0) ? TotusStrings.Extensions.allSites : $0 }
            .sorted()
            .filter { seen.insert($0).inserted }
    }
}
