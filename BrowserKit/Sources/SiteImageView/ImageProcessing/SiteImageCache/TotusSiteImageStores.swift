// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Common
import Foundation
import Kingfisher
import UIKit

/// The site image caches of each profile: images and favicon addresses on disk for its normal tabs and in memory
/// for its private tabs, and in memory for images shown without a profile. No profile reads another's, since a
/// favicon cache shared between sessions can be used to follow them.
public final class TotusSiteImageStores: @unchecked Sendable {
    public static let shared = TotusSiteImageStores()

    struct Stores: Sendable {
        let imageCache: SiteImageCache
        let urlCache: FaviconURLCache
        /// Set when the stores are cleared: from then on they write nothing.
        let cleared: TotusClearedFlag
        let diskImageCache: TotusDiskImageCache?
        /// The folder of a profile's normal tabs; nil for stores kept in memory.
        let folder: URL?
    }

    private enum Key: Hashable {
        case profile(UUID, isPrivate: Bool)
        case none
    }

    private let lock = NSLock()
    private var stores: [Key: Stores] = [:]
    private let directory: URL

    /// - Parameter directory: where each profile's caches go, in a folder named after it.
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TotusSiteImages", isDirectory: true)
    }

    func stores(for scope: SiteImageScope?) -> Stores {
        let key = Self.key(for: scope)
        return lock.withLock {
            if let existing = stores[key] { return existing }
            let made = makeStores(for: key)
            stores[key] = made
            return made
        }
    }

    /// Clears what is kept for a profile's normal and private tabs; nil is the default profile.
    public func clear(profileID: UUID?) {
        let id = profileID ?? Self.defaultProfileID
        let removed = lock.withLock {
            [Key.profile(id, isPrivate: false), Key.profile(id, isPrivate: true)].compactMap { key in
                stores.removeValue(forKey: key).map { (key, $0) }
            }
        }
        discard(removed)
        try? FileManager.default.removeItem(at: profileDirectory(id))
    }

    /// Clears what is kept for private tabs.
    public func endPrivateBrowsing() {
        let removed = lock.withLock {
            let keys = stores.keys.filter { key in
                guard case .profile(_, isPrivate: true) = key else { return false }
                return true
            }
            return keys.compactMap { key in stores.removeValue(forKey: key).map { (key, $0) } }
        }
        discard(removed)
    }

    /// Clears what is kept for every profile and for images shown without one.
    public func clearAll() {
        let removed = lock.withLock {
            defer { stores.removeAll() }
            return stores.map { ($0.key, $0.value) }
        }
        discard(removed)
        try? FileManager.default.removeItem(at: directory)
    }

    /// Deletes the caches every profile shared before they were kept apart.
    public func removeSharedCaches() {
        ImageCache.default.clearMemoryCache()
        ImageCache.default.clearDiskCache()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("favicon-url-cache"))
    }

    func profileDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    // MARK: - Private

    /// The ID of the default profile, which scopes give as nil.
    private static let defaultProfileID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private static func key(for scope: SiteImageScope?) -> Key {
        guard let scope else { return .none }
        return .profile(scope.profileID ?? defaultProfileID, isPrivate: scope.isPrivate)
    }

    private func makeStores(for key: Key) -> Stores {
        let cleared = TotusClearedFlag()
        guard case let .profile(id, isPrivate: false) = key else {
            return Stores(imageCache: DefaultSiteImageCache(imageCache: TotusMemoryImageCache()),
                          urlCache: DefaultFaviconURLCache(fileManager: TotusURLCacheFile(url: nil, cleared: cleared)),
                          cleared: cleared,
                          diskImageCache: nil,
                          folder: nil)
        }
        let folder = profileDirectory(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let diskImageCache = TotusDiskImageCache(folder: folder, cleared: cleared)
        let imageCache: DefaultImageCache = diskImageCache ?? TotusMemoryImageCache()
        let urlFile = TotusURLCacheFile(url: folder.appendingPathComponent("favicon-url-cache"), cleared: cleared)
        return Stores(imageCache: DefaultSiteImageCache(imageCache: imageCache),
                      urlCache: DefaultFaviconURLCache(fileManager: urlFile),
                      cleared: cleared,
                      diskImageCache: diskImageCache,
                      folder: folder)
    }

    /// Stops the stores writing, and deletes their folder once the writes already queued are done, unless the
    /// profile has new stores by then.
    private func discard(_ removed: [(Key, Stores)]) {
        for (key, removedStores) in removed {
            removedStores.cleared.set()
            guard let folder = removedStores.folder else { continue }
            try? FileManager.default.removeItem(at: folder)
            removedStores.diskImageCache?.clearDisk { [weak self] in
                guard let self, !hasStores(for: key) else { return }
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    private func hasStores(for key: Key) -> Bool {
        lock.withLock { stores[key] != nil }
    }
}

/// Set once, when a profile's caches are cleared.
final class TotusClearedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}

/// A profile's images on disk, written until its caches are cleared.
final class TotusDiskImageCache: DefaultImageCache, @unchecked Sendable {
    private let cache: ImageCache
    private let cleared: TotusClearedFlag

    init?(folder: URL, cleared: TotusClearedFlag) {
        guard let cache = try? ImageCache(name: "images", cacheDirectoryURL: folder) else { return nil }
        self.cache = cache
        self.cleared = cleared
    }

    func retrieve(forKey key: String) async throws -> UIImage? {
        try await cache.retrieve(forKey: key)
    }

    func retrieveFromMemory(forKey key: String) -> UIImage? {
        cache.retrieveFromMemory(forKey: key)
    }

    func store(image: UIImage, forKey key: String) {
        guard !cleared.isSet else { return }
        cache.store(image: image, forKey: key)
    }

    func clear() {
        cache.clear()
    }

    /// Empties the cache; `completion` runs once the writes queued before are done.
    func clearDisk(completion: @escaping @Sendable () -> Void) {
        cache.clearMemoryCache()
        cache.clearDiskCache(completion: completion)
    }
}

/// Images kept in memory only.
final class TotusMemoryImageCache: DefaultImageCache, @unchecked Sendable {
    private let cache = NSCache<NSString, UIImage>()

    func retrieve(forKey key: String) async throws -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func retrieveFromMemory(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(image: UIImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

/// The file favicon addresses are kept in, written until its profile's caches are cleared; nil keeps them in
/// memory only.
actor TotusURLCacheFile: URLCacheFileManager {
    private let url: URL?
    private let cleared: TotusClearedFlag

    init(url: URL?, cleared: TotusClearedFlag) {
        self.url = url
        self.cleared = cleared
    }

    func getURLCache() async -> Data? {
        guard let url else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Writes only into the profile's folder as it is: once the folder is deleted, nothing creates it again.
    func saveURLCache(data: Data) {
        guard let url, !cleared.isSet else { return }
        try? data.write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
    }
}

/// Fetches and keeps each favicon address for the profile the favicon is shown for.
struct TotusScopedFaviconURLHandler: FaviconURLHandler {
    private let stores: TotusSiteImageStores

    init(stores: TotusSiteImageStores = .shared) {
        self.stores = stores
    }

    func getFaviconURL(model: SiteImageModel) async throws -> URL {
        try await handler(for: model.totusScope).getFaviconURL(model: model)
    }

    /// Addresses not given for a profile are not kept.
    func cacheFaviconURL(cacheKey: String, faviconURL: URL) {}

    func cacheFaviconURL(cacheKey: String, faviconURL: URL, totusScope: SiteImageScope?) {
        handler(for: totusScope).cacheFaviconURL(cacheKey: cacheKey, faviconURL: faviconURL)
    }

    func clearCache() {
        stores.clearAll()
    }

    private func handler(for scope: SiteImageScope?) -> DefaultFaviconURLHandler {
        DefaultFaviconURLHandler(urlFetcher: DefaultFaviconURLFetcher(network: DefaultHTMLDataRequest(totusScope: scope)),
                                 urlCache: stores.stores(for: scope).urlCache)
    }
}

/// Fetches and keeps each image for the profile it is shown for.
struct TotusScopedImageHandler: ImageHandler {
    private let stores: TotusSiteImageStores
    private let letterImageGenerator: LetterImageGenerator

    init(letterImageGenerator: LetterImageGenerator = DefaultLetterImageGenerator(),
         stores: TotusSiteImageStores = .shared) {
        self.letterImageGenerator = letterImageGenerator
        self.stores = stores
    }

    func fetchFavicon(imageModel: SiteImageModel) async -> UIImage {
        await handler(for: imageModel.totusScope).fetchFavicon(imageModel: imageModel)
    }

    func fetchFaviconFromMemory(imageModel: SiteImageModel) -> UIImage? {
        handler(for: imageModel.totusScope).fetchFaviconFromMemory(imageModel: imageModel)
    }

    func fetchHeroImage(imageModel: SiteImageModel) async throws -> UIImage {
        try await handler(for: imageModel.totusScope).fetchHeroImage(imageModel: imageModel)
    }

    func clearCache() {
        stores.clearAll()
    }

    private func handler(for scope: SiteImageScope?) -> DefaultImageHandler {
        DefaultImageHandler(imageCache: stores.stores(for: scope).imageCache,
                            letterImageGenerator: letterImageGenerator)
    }
}
#endif
