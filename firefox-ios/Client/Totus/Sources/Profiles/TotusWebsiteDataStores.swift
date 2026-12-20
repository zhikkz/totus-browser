// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import Network
import WebKit

/// The website data of each profile: a persistent store, and a store for its private tabs that keeps nothing.
/// The default profile's persistent store is WebKit's default store, so it holds the data from before profiles.
@MainActor
final class TotusWebsiteDataStores {
    static let shared = TotusWebsiteDataStores()

    private let makePersistentStore: @MainActor (UUID) -> WKWebsiteDataStore
    private let makeDefaultStore: @MainActor () -> WKWebsiteDataStore
    private let removePersistentStore: @MainActor (UUID) async throws -> Void
    private let persistentStoreIDs: @MainActor () async -> [UUID]
    private var persistentStores: [UUID: WKWebsiteDataStore] = [:]
    private var privateStores: [UUID: WKWebsiteDataStore] = [:]
    private var available = Set<UUID>()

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
            if !available.contains(key) { store.proxyConfigurations = [TotusProfileRoutes.unreachable] }
            privateStores[key] = store
            return store
        }
        return persistentStore(for: key)
    }

    /// Keep WebKit offline until the profile list is usable, including while an upgrade awaits consent.
    func setAvailable(_ ready: Bool, forProfile profileID: UUID?) {
        let key = profileID ?? TotusProfile.defaultID
        if ready {
            available.insert(key)
        } else {
            available.remove(key)
        }
        if key == TotusProfile.defaultID || persistentStores[key] != nil {
            persistentStore(for: key).proxyConfigurations = ready ? [] : [TotusProfileRoutes.unreachable]
        }
        privateStores[key]?.proxyConfigurations = ready ? [] : [TotusProfileRoutes.unreachable]
    }

    /// The profile a store belongs to (the default profile's ID for its stores), or `TotusProfile.unknownID`.
    func profileID(of store: WKWebsiteDataStore) -> UUID {
        if let key = persistentStores.first(where: { $0.value === store })?.key { return key }
        if let key = privateStores.first(where: { $0.value === store })?.key { return key }
        if store === makeDefaultStore() { return TotusProfile.defaultID }
        return TotusProfile.unknownID
    }

    /// Drops every profile's private data. The next private tab of a profile gets a new store.
    func endPrivateBrowsing() {
        privateStores.removeAll()
    }

    /// Forgets a profile's stores and deletes its website data. Its web views must be closed first.
    func removeData(forProfile profileID: UUID) async throws {
        guard profileID != TotusProfile.defaultID else { return }
        persistentStores[profileID] = nil
        privateStores[profileID] = nil
        available.remove(profileID)
        try await removePersistentStore(profileID)
    }

    /// The profiles whose website data WebKit keeps, whether or not the profile list names them.
    func profileIDsWithWebsiteData() async -> [UUID] {
        await persistentStoreIDs().filter { $0 != TotusProfile.defaultID }
    }

    private func persistentStore(for key: UUID) -> WKWebsiteDataStore {
        if let store = persistentStores[key] { return store }
        let store = key == TotusProfile.defaultID ? makeDefaultStore() : makePersistentStore(key)
        if !available.contains(key) { store.proxyConfigurations = [TotusProfileRoutes.unreachable] }
        persistentStores[key] = store
        return store
    }
}
