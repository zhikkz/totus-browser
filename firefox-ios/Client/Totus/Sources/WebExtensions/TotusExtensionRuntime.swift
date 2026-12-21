// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Shared
import WebKit

/// What a profile's extension pages (background, popup, options) use: the profile's website data
/// and its WebKit switches.
struct TotusExtensionProfileSetup {
    let dataStore: WKWebsiteDataStore
    let preferences: WKPreferences
    /// The switches the profile needs off that WebKit left on. Its extensions do not run then.
    let switchesLeftOn: [TotusWebKitSwitch]
}

/// An extension's action for a tab, which its button in the page button performs.
@MainActor
struct TotusExtensionAction {
    let context: WKWebExtensionContext
    let action: WKWebExtension.Action

    var title: String {
        action.label.isEmpty ? (context.webExtension.displayName ?? "") : action.label
    }

    var item: TotusPageButtonState.ExtensionItem {
        TotusPageButtonState.ExtensionItem(id: context.uniqueIdentifier,
                                           title: title,
                                           badge: action.badgeText,
                                           isEnabled: action.isEnabled)
    }
}

/// Runs installed extensions (M5): one `WKWebExtensionController` for each profile with an extension enabled in it,
/// which keeps the extensions' storage under the profile's ID. A profile without extensions gives its pages none.
///
/// It takes part in profile changes as the tabs of a window do: a profile's controller is dropped before its
/// switches change, and made again with the new ones for the next tab that needs it.
@MainActor
final class TotusExtensionRuntime: TotusProfileTabHosting {
    typealias LoadExtension = @MainActor (URL) async throws -> WKWebExtension
    typealias ProfileSetup = @MainActor (UUID) -> TotusExtensionProfileSetup
    /// Closes the web views of the profiles, makes the change, and brings their selected tabs back.
    typealias ReloadProfiles = @MainActor (Set<UUID>, () -> Void) async -> Void

    static let shared = TotusExtensionRuntime()
    static let dataTypes: Set<WKWebExtension.DataType> = [.local, .session, .synchronized]

    private(set) var list = TotusExtensionList.empty
    /// Why an extension could not be loaded, by its ID.
    private(set) var loadErrors: [UUID: String] = [:]
    private var isStarted = false
    private var webExtensions: [UUID: WKWebExtension] = [:]
    private var controllers: [UUID: WKWebExtensionController] = [:]
    private let registry: TotusExtensionRegistry
    private let loadExtension: LoadExtension
    private let profileSetup: ProfileSetup
    private let reloadProfiles: ReloadProfiles
    private let fileManager: FileManager
    private let logger: Logger
    private let delegate: (any WKWebExtensionControllerDelegate)?
    private let actionsDidChange: @MainActor () -> Void

    init(registry: TotusExtensionRegistry = .standard,
         loadExtension: @escaping LoadExtension = { try await WKWebExtension(resourceBaseURL: $0) },
         profileSetup: @escaping ProfileSetup = TotusExtensionRuntime.setup(ofProfile:),
         reloadProfiles: @escaping ReloadProfiles = { profileIDs, change in
             await TotusProfileManager.shared.reloadWebViews(ofProfiles: profileIDs, after: change)
         },
         fileManager: FileManager = .default,
         logger: Logger = DefaultLogger.shared,
         delegate: (any WKWebExtensionControllerDelegate)? = TotusExtensionControllerDelegate(),
         actionsDidChange: @escaping @MainActor () -> Void = { TotusExtensionTabs.shared.actionsDidChange() }) {
        self.registry = registry
        self.loadExtension = loadExtension
        self.profileSetup = profileSetup
        self.reloadProfiles = reloadProfiles
        self.fileManager = fileManager
        self.logger = logger
        self.delegate = delegate
        self.actionsDidChange = actionsDidChange
    }

    /// Reads the list of installed extensions, so that tabs restored next get their profile's controller, and
    /// loads the extensions in the background. What an install left unfinished is deleted. Does nothing while the
    /// feature is off.
    @discardableResult
    func start(prefs: Prefs?) -> Task<Void, Never>? {
        guard TotusFeatureFlags(prefs: prefs).isEnabled(.webExtensions) else { return nil }
        return start()
    }

    @discardableResult
    func start() -> Task<Void, Never> {
        try? fileManager.removeItem(at: registry.stagingDirectory)
        do {
            list = try registry.load()
        } catch {
            logger.log("Could not read the installed extensions: \(error)", level: .warning, category: .webview)
            list = .empty
        }
        isStarted = true
        return Task { await prepareExtensions() }
    }

    /// Whether extensions run: the feature is on and the list was read.
    var isRunning: Bool {
        isStarted
    }

    /// The controller of a profile with an extension enabled in it, for its tabs' web views.
    func controller(forProfile profileID: UUID) -> WKWebExtensionController? {
        guard TotusProfileManager.shared.listState == .ready else { return nil }
        guard isStarted, list.extensions.contains(where: { $0.runs(inProfile: profileID) }) else { return nil }
        if let controller = controllers[profileID] { return controller }
        let setup = profileSetup(profileID)
        guard setup.switchesLeftOn.isEmpty else {
            logger.log("WebKit cannot apply the profile’s privacy settings to extensions.",
                       level: .warning,
                       category: .webview)
            return nil
        }
        let controller = WKWebExtensionController(configuration: Self.configuration(for: profileID, setup: setup))
        controller.delegate = delegate
        controllers[profileID] = controller
        loadContexts(into: controller, profileID: profileID)
        return controller
    }

    /// The profile's controller if its tabs have one already.
    func runningController(ofProfile profileID: UUID) -> WKWebExtensionController? {
        controllers[profileID]
    }

    /// The extension a context of a controller runs.
    func installed(withContext context: WKWebExtensionContext) -> TotusInstalledExtension? {
        list.extensions.first { $0.contextIdentifier == context.uniqueIdentifier }
    }

    /// Keeps what the person granted an extension when it asked, for every profile it runs in and the next launch.
    func recordGrants(permissions: Set<String>, hostPatterns: Set<String>, to context: WKWebExtensionContext) {
        guard let installed = installed(withContext: context),
              let index = list.extensions.firstIndex(where: { $0.id == installed.id }) else { return }
        var updated = list
        var granted = updated.extensions[index]
        granted.grantedPermissions = (Set(granted.grantedPermissions).union(permissions)).sorted()
        granted.grantedHostPatterns = (Set(granted.grantedHostPatterns).union(hostPatterns)).sorted()
        guard granted != installed else { return }
        updated.extensions[index] = granted
        do {
            try registry.save(updated)
            list = updated
        } catch {
            logger.log("Could not save the installed extensions: \(error)", level: .warning, category: .webview)
        }
        for controller in controllers.values {
            guard let other = controller.extensionContexts.first(where: {
                $0.uniqueIdentifier == context.uniqueIdentifier && $0 !== context
            }) else { continue }
            Self.grant(permissions: permissions, hostPatterns: hostPatterns, to: other)
        }
    }

    /// The actions for the tab of the extensions of its profile that have one, by name.
    func actions(for tab: any WKWebExtensionTab, ofProfile profileID: UUID) -> [TotusExtensionAction] {
        guard let controller = controllers[profileID] else { return [] }
        return controller.extensionContexts
            .compactMap { context in context.action(for: tab).map { TotusExtensionAction(context: context, action: $0) } }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func configuration(for profileID: UUID,
                              setup: TotusExtensionProfileSetup) -> WKWebExtensionController.Configuration {
        let configuration = WKWebExtensionController.Configuration(identifier: profileID)
        configuration.defaultWebsiteDataStore = setup.dataStore
        let webViewConfiguration: WKWebViewConfiguration = configuration.webViewConfiguration
        webViewConfiguration.websiteDataStore = setup.dataStore
        webViewConfiguration.preferences = setup.preferences
        configuration.webViewConfiguration = webViewConfiguration
        return configuration
    }

    static func setup(ofProfile profileID: UUID) -> TotusExtensionProfileSetup {
        let policy = TotusProfileManager.shared.pagePolicy(inProfile: profileID)
        let preferences = TotusWebPreferences.shared.extensionPagePreferences(policy: policy)
        return TotusExtensionProfileSetup(
            dataStore: TotusWebsiteDataStores.shared.store(forProfile: profileID, isPrivate: false),
            preferences: preferences,
            switchesLeftOn: policy.switchesLeftOn(in: preferences)
        )
    }

    /// Adds an extension just installed, loaded from its folder: the list is saved, and the web views of the
    /// profiles it runs in come back with it.
    func add(_ installed: TotusInstalledExtension, webExtension: WKWebExtension) async throws {
        guard list.installed(withID: installed.id) == nil else { return }
        var updated = list
        updated.extensions.append(installed)
        try registry.save(updated)
        await reloadProfiles(installed.isEnabled ? installed.profileIDs : []) {
            list = updated
            webExtensions[installed.id] = webExtension
        }
        actionsDidChange()
    }

    /// Saves a change to an installed extension, such as turning it off or where it runs. The web views of the
    /// profiles it ran in and runs in now come back with the change.
    func update(_ changed: TotusInstalledExtension) async throws {
        guard let index = list.extensions.firstIndex(where: { $0.id == changed.id }) else { return }
        let previous = list.extensions[index]
        var updated = list
        updated.extensions[index] = changed
        try registry.save(updated)
        if !Self.profilesRunning(changed).isEmpty, webExtensions[changed.id] == nil {
            await load(changed.id)
        }
        await reloadProfiles(Self.profilesRunning(previous).union(Self.profilesRunning(changed))) {
            list = updated
        }
        actionsDidChange()
    }

    /// Saves an extension whose files were replaced by a newer version. The web views of the profiles it runs in
    /// come back with the new version.
    func replace(_ updated: TotusInstalledExtension, webExtension: WKWebExtension) async throws {
        guard let index = list.extensions.firstIndex(where: { $0.id == updated.id }) else {
            throw TotusExtensionInstallError.notInstalled
        }
        var changed = list
        changed.extensions[index] = updated
        try registry.save(changed)
        await reloadProfiles(Self.profilesRunning(updated)) {
            list = changed
            webExtensions[updated.id] = webExtension
            loadErrors[updated.id] = nil
        }
        actionsDidChange()
    }

    /// The address of the extension's options page, when it has one and is loaded.
    func optionsPageURL(of id: UUID) -> URL? {
        guard let installed = list.installed(withID: id),
              let webExtension = webExtensions[id],
              webExtension.hasOptionsPage else { return nil }
        return Self.context(for: installed, webExtension: webExtension).optionsPageURL
    }

    /// Removes the extension: from the list, what it stored in each of the profiles, and its files.
    func remove(_ id: UUID, storedInProfiles profileIDs: Set<UUID>) async throws {
        guard let installed = list.installed(withID: id) else { return }
        var updated = list
        updated.extensions.removeAll { $0.id == id }
        try registry.save(updated)
        await reloadProfiles(Self.profilesRunning(installed)) {
            list = updated
            webExtensions[id] = nil
            loadErrors[id] = nil
        }
        for profileID in profileIDs.union(installed.profileIDs) {
            let controller = controllers[profileID] ?? WKWebExtensionController(configuration: .init(identifier: profileID))
            let records = await controller.dataRecords(ofTypes: Self.dataTypes)
                .filter { $0.uniqueIdentifier == installed.contextIdentifier }
            guard !records.isEmpty else { continue }
            await controller.removeData(ofTypes: Self.dataTypes, from: records)
        }
        try? fileManager.removeItem(at: registry.folder(of: id))
        actionsDidChange()
    }

    private static func profilesRunning(_ installed: TotusInstalledExtension) -> Set<UUID> {
        installed.isEnabled ? installed.profileIDs : []
    }

    // MARK: - TotusProfileTabHosting

    func totusTearDownWebViews(ofProfile profileID: UUID?) async {
        dropController(ofProfile: profileID ?? TotusProfile.defaultID)
    }

    func totusRestoreSelectedTab(ofProfile profileID: UUID?) {}

    /// Deletes what the profile's extensions stored, and takes the profile out of every extension.
    func totusRemoveTabs(ofProfile profileID: UUID) async {
        dropController(ofProfile: profileID)
        let controller = WKWebExtensionController(configuration: .init(identifier: profileID))
        let records = await controller.dataRecords(ofTypes: Self.dataTypes)
        await controller.removeData(ofTypes: Self.dataTypes, from: records)
        guard list.extensions.contains(where: { $0.profileIDs.contains(profileID) }) else { return }
        var updated = list
        updated.removeProfile(profileID)
        do {
            try registry.save(updated)
            list = updated
        } catch {
            logger.log("Could not save the installed extensions: \(error)", level: .warning, category: .webview)
        }
    }

    func totusClearTabsHistory(ofProfile profileID: UUID?) {}

    /// The profiles extensions are enabled in, so that resetting the profiles deletes what they stored.
    func totusTabProfileIDs() -> Set<UUID> {
        Set(list.extensions.flatMap(\.profileIDs))
    }

    // MARK: - Loading

    private func prepareExtensions() async {
        for installed in list.extensions where installed.isEnabled && !installed.profileIDs.isEmpty {
            guard webExtensions[installed.id] == nil else { continue }
            await load(installed.id)
        }
        for (profileID, controller) in controllers {
            loadContexts(into: controller, profileID: profileID)
        }
        actionsDidChange()
    }

    private func load(_ id: UUID) async {
        do {
            webExtensions[id] = try await loadExtension(registry.folder(of: id))
            loadErrors[id] = nil
        } catch {
            loadErrors[id] = Self.describe(error)
            logger.log("Could not load an extension: \(error)", level: .warning, category: .webview)
        }
    }

    private func loadContexts(into controller: WKWebExtensionController, profileID: UUID) {
        let loaded = Set(controller.extensionContexts.map(\.uniqueIdentifier))
        for installed in list.extensions where installed.runs(inProfile: profileID) {
            guard !loaded.contains(installed.contextIdentifier),
                  let webExtension = webExtensions[installed.id] else { continue }
            let context = Self.context(for: installed, webExtension: webExtension)
            do {
                try controller.load(context)
            } catch {
                loadErrors[installed.id] = Self.describe(error)
                logger.log("Could not start an extension: \(error)", level: .warning, category: .webview)
            }
        }
    }

    /// The error's domain, code and description: WebKit's errors describe themselves only by their class.
    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
    }

    /// The extension's pages keep the same address across launches, so what they keep for their origin stays.
    static func context(for installed: TotusInstalledExtension,
                        webExtension: WKWebExtension) -> WKWebExtensionContext {
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = installed.contextIdentifier
        if let baseURL = URL(string: "webkit-extension://\(installed.contextIdentifier)/") {
            context.baseURL = baseURL
        }
        context.hasAccessToPrivateData = installed.runsInPrivateTabs
        context.isInspectable = TotusDevTools.shared.allowsWebInspector
        grant(permissions: Set(installed.grantedPermissions), hostPatterns: Set(installed.grantedHostPatterns), to: context)
        return context
    }

    private static func grant(permissions: Set<String>, hostPatterns: Set<String>, to context: WKWebExtensionContext) {
        for name in permissions {
            context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: name))
        }
        for pattern in hostPatterns {
            guard let matchPattern = try? WKWebExtension.MatchPattern(string: pattern) else { continue }
            context.setPermissionStatus(.grantedExplicitly, for: matchPattern)
        }
    }

    private func dropController(ofProfile profileID: UUID) {
        guard let controller = controllers.removeValue(forKey: profileID) else { return }
        for context in controller.extensionContexts {
            try? controller.unload(context)
        }
    }
}
