// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Network
import WebEngine
import WebKit

/// The website data of each profile: a persistent store, and a store for its private tabs that keeps nothing.
/// The default profile's persistent store is WebKit's default store, so it holds the data from before profiles.
/// Both stores of a profile use its proxy; a store whose profile has no proxy set yet cannot connect.
@MainActor
final class TotusWebsiteDataStores {
    static let shared = TotusWebsiteDataStores()

    private let makePersistentStore: @MainActor (UUID) -> WKWebsiteDataStore
    private let makeDefaultStore: @MainActor () -> WKWebsiteDataStore
    private let removePersistentStore: @MainActor (UUID) async throws -> Void
    private let persistentStoreIDs: @MainActor () async -> [UUID]
    private var persistentStores: [UUID: WKWebsiteDataStore] = [:]
    private var privateStores: [UUID: WKWebsiteDataStore] = [:]
    private var proxies: [UUID: [ProxyConfiguration]] = [:]

    init(makePersistentStore: @escaping @MainActor (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) },
         makeDefaultStore: @escaping @MainActor () -> WKWebsiteDataStore = { WKWebsiteDataStore.default() },
         removePersistentStore: @escaping @MainActor (UUID) async throws -> Void = {
             try await WKWebsiteDataStore.remove(forIdentifier: $0)
         },
         persistentStoreIDs: @escaping @MainActor () async -> [UUID] = {
             await WKWebsiteDataStore.allDataStoreIdentifiers
         }) {
        self.makePersistentStore = makePersistentStore
        self.makeDefaultStore = makeDefaultStore
        self.removePersistentStore = removePersistentStore
        self.persistentStoreIDs = persistentStoreIDs
    }

    /// The store for a profile's tabs (nil is the default profile).
    func store(forProfile profileID: UUID?, isPrivate: Bool) -> WKWebsiteDataStore {
        let key = profileID ?? TotusProfile.defaultID
        if isPrivate {
            if let store = privateStores[key] { return store }
            let store = WKWebsiteDataStore.nonPersistent()
            store.proxyConfigurations = proxies[key] ?? [TotusProxyRoutes.unreachable]
            privateStores[key] = store
            return store
        }
        return persistentStore(for: key)
    }

    /// Sets a profile's proxy on both its stores. A store that web views have used keeps its connections unless
    /// `forcingSessionReset` is set, and then those web views must be gone first: see
    /// `DefaultWKEngineConfigurationProvider.applyProxyConfigurations(_:forcingSessionReset:)`.
    func setProxyConfigurations(_ configurations: [ProxyConfiguration],
                                forProfile profileID: UUID?,
                                forcingSessionReset: Bool) {
        let key = profileID ?? TotusProfile.defaultID
        proxies[key] = configurations
        let stack = DefaultWKEngineConfigurationProvider.totusProxyStack(configurations,
                                                                         forcingSessionReset: forcingSessionReset)
        // The default store is set at once: web views outside tabs use it too.
        if key == TotusProfile.defaultID || persistentStores[key] != nil {
            persistentStore(for: key).proxyConfigurations = stack
        }
        privateStores[key]?.proxyConfigurations = stack
    }

    /// The profile a store belongs to (the default profile's ID for its stores), or `TotusProfile.unknownID`.
    func profileID(of store: WKWebsiteDataStore) -> UUID {
        if let key = persistentStores.first(where: { $0.value === store })?.key { return key }
        if let key = privateStores.first(where: { $0.value === store })?.key { return key }
        if store === makeDefaultStore() { return TotusProfile.defaultID }
        return TotusProfile.unknownID
    }

    func proxyConfigurations(forProfile profileID: UUID?) -> [ProxyConfiguration]? {
        proxies[profileID ?? TotusProfile.defaultID]
    }

    /// Drops every profile's private data. The next private tab of a profile gets a new store with its proxy.
    func endPrivateBrowsing() {
        privateStores.removeAll()
    }

    /// Forgets a profile's stores and deletes its website data. Its web views must be closed first.
    func removeData(forProfile profileID: UUID) async throws {
        guard profileID != TotusProfile.defaultID else { return }
        persistentStores[profileID] = nil
        privateStores[profileID] = nil
        proxies[profileID] = nil
        try await removePersistentStore(profileID)
    }

    /// The profiles whose website data WebKit keeps, whether or not the profile list names them.
    func profileIDsWithWebsiteData() async -> [UUID] {
        await persistentStoreIDs().filter { $0 != TotusProfile.defaultID }
    }

    private func persistentStore(for key: UUID) -> WKWebsiteDataStore {
        if let store = persistentStores[key] { return store }
        let store = key == TotusProfile.defaultID ? makeDefaultStore() : makePersistentStore(key)
        store.proxyConfigurations = proxies[key] ?? [TotusProxyRoutes.unreachable]
        persistentStores[key] = store
        return store
    }
}
