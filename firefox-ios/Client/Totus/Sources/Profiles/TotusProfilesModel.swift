// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Combine
import Foundation

/// The profiles page in Settings: the list, its editor and what its buttons do.
@MainActor
final class TotusProfilesModel: ObservableObject {
    @Published private(set) var profiles: [TotusProfile]
    /// The profile being edited or added, shown in a sheet.
    @Published var editing: TotusProfileDraft?
    /// A failed save, deletion, export or import, shown in an alert.
    @Published var failure: String?
    /// The choices of an export being prepared, shown in a sheet.
    @Published var exporting: TotusProfileExportOptions?
    /// The file of a finished export, for the system's file exporter to save.
    @Published var exportDocument: TotusProfileExportDocument?
    /// Whether the system's file importer is showing.
    @Published var isImporting = false
    /// What an import added, shown in an alert.
    @Published var importMessage: String?
    /// The profile the user asked to delete, shown in a confirmation with what its own library holds.
    @Published var removal: TotusProfileRemoval?

    private let manager: TotusProfileManager
    private let transfer: TotusProfileTransfer
    /// Opens a tab in the profile, with the page if there is one.
    private let openTab: @MainActor (TotusProfile, URL?) -> Void
    private let libraryContents: @MainActor (UUID) async -> TotusLibraryContents
    /// The device whose models a new profile's fingerprint template is picked from.
    private let device: TotusDeviceDescription
    /// Whether a new profile gets a fingerprint, and the editor shows its settings.
    let offersFingerprint: Bool
    private var subscription: AnyCancellable?

    init(manager: TotusProfileManager = .shared,
         transfer: TotusProfileTransfer? = nil,
         notificationCenter: NotificationCenter = .default,
         libraryContents: @escaping @MainActor (UUID) async -> TotusLibraryContents = { _ in TotusLibraryContents() },
         device: TotusDeviceDescription? = nil,
         offersFingerprint: Bool = false,
         openTab: @escaping @MainActor (TotusProfile, URL?) -> Void) {
        self.manager = manager
        self.device = device ?? .current()
        self.offersFingerprint = offersFingerprint
        self.transfer = transfer ?? TotusProfileTransfer(manager: manager)
        self.openTab = openTab
        self.libraryContents = libraryContents
        profiles = manager.profiles
        subscription = notificationCenter
            .publisher(for: TotusProfileManager.didChangeNotification, object: manager)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.profiles = manager.profiles }
            }
    }

    nonisolated static func displayName(of profile: TotusProfile) -> String {
        profile.name.isEmpty ? TotusStrings.Profiles.defaultName : profile.name
    }

    nonisolated static func proxySummary(of profile: TotusProfile) -> String {
        guard let proxy = profile.proxy else { return TotusStrings.Profiles.direct }
        let host = proxy.normalizedHost.contains(":") ? "[\(proxy.normalizedHost)]" : proxy.normalizedHost
        return "\(proxy.kind.displayName) · \(host):\(proxy.port)"
    }

    /// The first color no other profile has, so new profiles are told apart.
    var newProfileColor: TotusProfileColor {
        let used = Set(profiles.map(\.color))
        return TotusProfileColor.allCases.first { $0 != .gray && !used.contains($0) } ?? .blue
    }

    func add() {
        editing = TotusProfileDraft(profile: nil,
                                    credential: nil,
                                    newColor: newProfileColor,
                                    newFingerprint: offersFingerprint ? newFingerprint() : nil)
    }

    /// Fingerprint settings for a profile that has none yet: a random template like this device, and a random seed.
    func newFingerprint() -> TotusFingerprintSettings {
        TotusFingerprintSettings.random(for: device)
    }

    func edit(_ profile: TotusProfile) {
        editing = TotusProfileDraft(profile: profile, credential: manager.credential(forProfile: profile.id))
    }

    /// Saves the draft and closes its editor. On failure the editor stays open.
    func save(_ draft: TotusProfileDraft) async {
        guard draft.isValid else { return }
        do {
            try await manager.save(draft.profile(), credential: draft.credentialChange)
            editing = nil
        } catch {
            failure = TotusStrings.Profiles.saveFailed
        }
    }

    func duplicate(_ profile: TotusProfile) async {
        let name = String(format: TotusStrings.Profiles.copyName, Self.displayName(of: profile))
        do {
            try await manager.duplicate(profile.id, named: name)
        } catch {
            failure = TotusStrings.Profiles.saveFailed
        }
    }

    /// Asks before deleting the profile, saying what its own library holds.
    func askToRemove(_ profile: TotusProfile) async {
        guard !profile.isDefault else { return }
        removal = TotusProfileRemoval(profile: profile, contents: await libraryContents(profile.id))
    }

    static func removalMessage(for removal: TotusProfileRemoval) -> String {
        let contents = removal.contents
        guard !contents.isEmpty else { return TotusStrings.Profiles.deleteMessage }
        let library = String(format: TotusStrings.Profiles.deleteLibraryMessage,
                             contents.bookmarks,
                             contents.pinnedSites,
                             contents.readingList)
        return TotusStrings.Profiles.deleteMessage + " " + library
    }

    func remove(_ profile: TotusProfile) async {
        do {
            try await manager.remove(profile.id)
        } catch {
            failure = TotusStrings.Profiles.removeFailed
        }
    }

    func openNewTab(in profile: TotusProfile) {
        openTab(profile, nil)
    }

    func openSelfCheck(in profile: TotusProfile) {
        openTab(profile, TotusSelfCheckHandler.url)
    }

    // MARK: - Export and import

    func startExport() {
        exporting = TotusProfileExportOptions(profileIDs: Set(profiles.map(\.id)))
    }

    /// Writes the chosen profiles to a file for the file exporter.
    func export(_ options: TotusProfileExportOptions) async {
        guard !options.profileIDs.isEmpty else { return }
        let file = await transfer.export(options.profileIDs, includingCookies: options.includesCookies)
        do {
            exportDocument = try TotusProfileExportDocument(file: file)
        } catch {
            failure = TotusStrings.Profiles.Export.failed
        }
    }

    /// Closes the export sheet once the file is saved.
    func exportDidFinish(_ result: Result<URL, Error>) {
        exportDocument = nil
        switch result {
        case .success:
            exporting = nil
        case .failure:
            failure = TotusStrings.Profiles.Export.failed
        }
    }

    /// Called whenever the file exporter closes, after `exportDidFinish(_:)` too; keeps the export sheet open.
    func exportWasCancelled() {
        exportDocument = nil
    }

    func startImport() {
        isImporting = true
    }

    /// Adds the profiles of the export file at `url`, which the file importer gave.
    func importFile(at url: URL) async {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let file = try TotusProfileTransfer.read(Data(contentsOf: url))
            let summary = try await transfer.importProfiles(from: file)
            importMessage = Self.importMessage(for: summary)
        } catch TotusProfileImportError.notAProfileFile {
            failure = TotusStrings.Profiles.Import.notAProfileFile
        } catch TotusProfileImportError.newerVersion {
            failure = TotusStrings.Profiles.Import.newerVersion
        } catch {
            failure = TotusStrings.Profiles.Import.failed
        }
    }

    static func importMessage(for summary: TotusProfileImportSummary) -> String {
        var message = String(format: TotusStrings.Profiles.Import.count, summary.profiles.count)
        if summary.credentialsToEnter > 0 {
            message += " " + String(format: TotusStrings.Profiles.Import.credentials, summary.credentialsToEnter)
        }
        return message
    }
}

/// A profile about to be deleted, and what its own library holds.
struct TotusProfileRemoval: Equatable, Identifiable {
    let profile: TotusProfile
    let contents: TotusLibraryContents

    var id: UUID { profile.id }
}

/// What an export includes.
struct TotusProfileExportOptions: Equatable, Identifiable {
    let id = UUID()
    var profileIDs: Set<UUID>
    var includesCookies = false
}

extension TotusProxySettings.Kind {
    var displayName: String {
        switch self {
        case .http: return "HTTP"
        case .https: return "HTTPS"
        case .socks5: return "SOCKS5"
        }
    }
}
