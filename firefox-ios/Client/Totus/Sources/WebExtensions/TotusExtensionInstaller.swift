// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import WebKit

/// A package read and checked, waiting for the person to confirm: its files are unpacked in the staging folder with
/// the background made runnable, and WebKit has read what it asks for.
struct TotusExtensionDraft {
    let id: UUID
    let source: TotusInstalledExtension.Source
    let storeID: String?
    let manifest: TotusExtensionManifest
    let webExtension: WKWebExtension
    let compatibility: TotusExtensionCompatibility
    /// The API permissions it requires that WebKit supports, granted on install.
    let permissions: [String]
    /// The sites it requires, including those of its content scripts, granted on install.
    let hostPatterns: [String]
    let folder: URL

    var name: String {
        webExtension.displayName ?? manifest.name
    }

    var version: String {
        webExtension.displayVersion ?? manifest.version
    }
}

enum TotusExtensionInstallError: Error, Equatable {
    case noManifest
    /// The compatibility check found it cannot run in Totus.
    case cannotRun
    /// It was removed before its update was saved.
    case notInstalled
}

/// Installs extension packages from the Chrome Web Store, Firefox Add-ons or a file (M5): `prepare` unpacks and
/// checks one without installing anything, `install` moves it into place once the person confirms, and `discard`
/// drops it.
@MainActor
final class TotusExtensionInstaller {
    static let manifestPath = "manifest.json"

    private let registry: TotusExtensionRegistry
    private let runtime: TotusExtensionRuntime
    private let loadExtension: TotusExtensionRuntime.LoadExtension
    private let fileManager: FileManager
    private let now: @MainActor () -> Date

    init(registry: TotusExtensionRegistry = .standard,
         runtime: TotusExtensionRuntime = .shared,
         loadExtension: @escaping TotusExtensionRuntime.LoadExtension = { try await WKWebExtension(resourceBaseURL: $0) },
         fileManager: FileManager = .default,
         now: @escaping @MainActor () -> Date = { Date() }) {
        self.registry = registry
        self.runtime = runtime
        self.loadExtension = loadExtension
        self.fileManager = fileManager
        self.now = now
    }

    /// `package` is a `.zip`, `.xpi` or `.crx` file.
    func prepare(package: Data,
                 source: TotusInstalledExtension.Source,
                 storeID: String?) async throws -> TotusExtensionDraft {
        let archive = try TotusZipArchive(data: try TotusExtensionPackage.zipArchive(from: package))
        guard let manifestData = try archive.file(at: Self.manifestPath) else {
            throw TotusExtensionInstallError.noManifest
        }
        let manifest = try TotusExtensionManifest(data: manifestData)
        let rewrite: Result<TotusExtensionBackgroundRewrite.Result?, TotusExtensionBackgroundRewrite.Error>
        do {
            rewrite = .success(try TotusExtensionBackgroundRewrite.rewrite(manifest: manifestData) { path in
                try? archive.file(at: path)
            })
        } catch let error as TotusExtensionBackgroundRewrite.Error {
            rewrite = .failure(error)
        }

        let id = UUID()
        let folder = registry.stagingDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            try archive.extract(to: folder, fileManager: fileManager)
            if case .success(let result?) = rewrite {
                try write(result, into: folder)
            }
            let webExtension = try await loadExtension(folder)
            let recognized = webExtension.requestedPermissions.union(webExtension.optionalPermissions)
            return TotusExtensionDraft(
                id: id,
                source: source,
                storeID: storeID,
                manifest: manifest,
                webExtension: webExtension,
                compatibility: TotusExtensionCompatibility(manifest: manifest,
                                                           recognizedPermissions: Set(recognized.map(\.rawValue)),
                                                           rewrite: rewrite),
                permissions: webExtension.requestedPermissions.map(\.rawValue).sorted(),
                hostPatterns: webExtension.allRequestedMatchPatterns.map(\.string).sorted(),
                folder: folder
            )
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    /// Moves the draft's files into place and adds it to the profiles' pages.
    @discardableResult
    func install(_ draft: TotusExtensionDraft,
                 inProfiles profileIDs: Set<UUID>,
                 runsInPrivateTabs: Bool) async throws -> TotusInstalledExtension {
        guard draft.compatibility.canInstall else { throw TotusExtensionInstallError.cannotRun }
        let destination = registry.folder(of: draft.id)
        try fileManager.createDirectory(at: registry.directory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: draft.folder, to: destination)
        let installed = TotusInstalledExtension(id: draft.id,
                                                source: draft.source,
                                                storeID: draft.storeID,
                                                name: draft.name,
                                                version: draft.version,
                                                manifestVersion: draft.manifest.manifestVersion,
                                                isEnabled: true,
                                                profileIDs: profileIDs,
                                                runsInPrivateTabs: runsInPrivateTabs,
                                                grantedPermissions: draft.permissions,
                                                grantedHostPatterns: draft.hostPatterns,
                                                installedAt: now())
        do {
            let webExtension = try await loadExtension(destination)
            try await runtime.add(installed, webExtension: webExtension)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        return installed
    }

    /// Replaces an installed extension's files with the draft's, a version from the same store. It keeps its ID, and
    /// so what it stored, where it runs, and what the person granted; what the new version requires is granted too.
    /// When the update cannot be saved, the previous files come back.
    @discardableResult
    func update(_ installed: TotusInstalledExtension,
                with draft: TotusExtensionDraft) async throws -> TotusInstalledExtension {
        guard draft.compatibility.canInstall else { throw TotusExtensionInstallError.cannotRun }
        guard runtime.list.installed(withID: installed.id) != nil else { throw TotusExtensionInstallError.notInstalled }
        let destination = registry.folder(of: installed.id)
        let previous = registry.stagingDirectory
            .appendingPathComponent("\(installed.id.uuidString)-previous", isDirectory: true)
        try? fileManager.removeItem(at: previous)
        try fileManager.createDirectory(at: registry.stagingDirectory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: destination, to: previous)
        var updated = installed
        updated.name = draft.name
        updated.version = draft.version
        updated.manifestVersion = draft.manifest.manifestVersion
        updated.grantedPermissions = Set(installed.grantedPermissions).union(draft.permissions).sorted()
        updated.grantedHostPatterns = Set(installed.grantedHostPatterns).union(draft.hostPatterns).sorted()
        do {
            try fileManager.moveItem(at: draft.folder, to: destination)
            let webExtension = try await loadExtension(destination)
            try await runtime.replace(updated, webExtension: webExtension)
        } catch {
            try? fileManager.removeItem(at: destination)
            try? fileManager.moveItem(at: previous, to: destination)
            throw error
        }
        try? fileManager.removeItem(at: previous)
        return updated
    }

    func discard(_ draft: TotusExtensionDraft) {
        try? fileManager.removeItem(at: draft.folder)
    }

    private func write(_ result: TotusExtensionBackgroundRewrite.Result, into folder: URL) throws {
        let protection = Data.WritingOptions.completeFileProtectionUntilFirstUserAuthentication
        try result.manifest.write(to: folder.appendingPathComponent(Self.manifestPath), options: [.atomic, protection])
        for (path, data) in result.addedFiles {
            guard TotusZipArchive.isSafe(path) else { throw TotusZipArchive.Error.invalidPath(path) }
            let file = folder.appendingPathComponent(path)
            try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: [.withoutOverwriting, protection])
        }
    }
}
