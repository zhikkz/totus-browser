// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

#if TOTUS
import Common
import Foundation
import Kingfisher
import LinkPresentation
import UIKit

/// Answers, for the images of sites a profile may never have been to, whether its history has a host.
public protocol TotusVisitedHosts: Sendable {
    /// Whether the history of a profile (nil is the default) has a visit to a page of `host`.
    func hasVisited(host: String, inProfile profileID: UUID?) async -> Bool
}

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
    private var visitedHosts: TotusVisitedHosts?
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

    /// Set by the app: until then, no site a profile may never have been to is fetched.
    public func setVisitedHosts(_ visitedHosts: TotusVisitedHosts?) {
        lock.withLock { self.visitedHosts = visitedHosts }
    }

    /// Whether the history of the scope's profile has the host of `siteURL`.
    func hasVisited(_ siteURL: URL, scope: SiteImageScope) async -> Bool {
        guard let host = siteURL.host?.lowercased(), !host.isEmpty,
              let visitedHosts = lock.withLock({ self.visitedHosts })
        else { return false }
        return await visitedHosts.hasVisited(host: host, inProfile: scope.profileID)
    }

    /// The root page of a site, the only page read for a site the profile may never have been to.
    static func siteRoot(of siteURL: URL) -> URL? {
        guard let scheme = siteURL.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = siteURL.host, !host.isEmpty
        else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = siteURL.port
        components.path = "/"
        return components.url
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

/// Fetches and keeps each favicon address for the profile the favicon is shown for. For a site the profile may
/// never have been to, the address comes from the profile's cache, or else from the site's root page once the
/// profile's history has the site's host.
struct TotusScopedFaviconURLHandler: FaviconURLHandler {
    private let stores: TotusSiteImageStores
    private let network: @Sendable (SiteImageScope?) -> HTMLDataRequest

    init(stores: TotusSiteImageStores = .shared,
         network: @escaping @Sendable (SiteImageScope?) -> HTMLDataRequest = { DefaultHTMLDataRequest(totusScope: $0) }) {
        self.stores = stores
        self.network = network
    }

    func getFaviconURL(model: SiteImageModel) async throws -> URL {
        guard let scope = model.totusScope, scope.onlyVisitedHosts else {
            return try await handler(for: model.totusScope).getFaviconURL(model: model)
        }
        if let cached = try? await stores.stores(for: scope).urlCache.getURLFromCache(cacheKey: model.cacheKey) {
            return cached
        }
        guard let root = TotusSiteImageStores.siteRoot(of: model.siteURL),
              await stores.hasVisited(model.siteURL, scope: scope)
        else { throw SiteImageError.noFaviconURLFound }
        let rootModel = SiteImageModel(id: model.id, imageType: .favicon, siteURL: root, totusScope: scope)
        return try await handler(for: scope).getFaviconURL(model: rootModel)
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
        DefaultFaviconURLHandler(urlFetcher: DefaultFaviconURLFetcher(network: network(scope)),
                                 urlCache: stores.stores(for: scope).urlCache)
    }
}

/// Fetches and keeps each image for the profile it is shown for. For a site the profile may never have been to,
/// the favicon is downloaded only once the profile's history has the site's host, and the hero image, which
/// would read the full address, only comes from the cache.
struct TotusScopedImageHandler: ImageHandler {
    private let stores: TotusSiteImageStores
    private let letterImageGenerator: LetterImageGenerator
    private let faviconFetcher: FaviconFetcher
    private let heroImageFetcher: HeroImageFetcher

    init(letterImageGenerator: LetterImageGenerator = DefaultLetterImageGenerator(),
         stores: TotusSiteImageStores = .shared,
         faviconFetcher: FaviconFetcher = DefaultFaviconFetcher(),
         heroImageFetcher: HeroImageFetcher = DefaultHeroImageFetcher()) {
        self.letterImageGenerator = letterImageGenerator
        self.stores = stores
        self.faviconFetcher = faviconFetcher
        self.heroImageFetcher = heroImageFetcher
    }

    func fetchFavicon(imageModel: SiteImageModel) async -> UIImage {
        await handler(for: imageModel).fetchFavicon(imageModel: imageModel)
    }

    func fetchFaviconFromMemory(imageModel: SiteImageModel) -> UIImage? {
        handler(for: imageModel).fetchFaviconFromMemory(imageModel: imageModel)
    }

    func fetchHeroImage(imageModel: SiteImageModel) async throws -> UIImage {
        try await handler(for: imageModel).fetchHeroImage(imageModel: imageModel)
    }

    func clearCache() {
        stores.clearAll()
    }

    private func handler(for model: SiteImageModel) -> DefaultImageHandler {
        let scope = model.totusScope
        guard let scope, scope.onlyVisitedHosts else {
            return DefaultImageHandler(imageCache: stores.stores(for: scope).imageCache,
                                       faviconFetcher: faviconFetcher,
                                       letterImageGenerator: letterImageGenerator,
                                       heroImageFetcher: heroImageFetcher)
        }
        let cache = TotusVisitedHostImageCache(cache: stores.stores(for: scope).imageCache,
                                               siteURL: model.siteURL,
                                               scope: scope,
                                               stores: stores)
        return DefaultImageHandler(imageCache: cache,
                                   faviconFetcher: TotusVisitedHostFaviconFetcher(siteURL: model.siteURL,
                                                                                  scope: scope,
                                                                                  stores: stores,
                                                                                  fetcher: faviconFetcher),
                                   letterImageGenerator: letterImageGenerator,
                                   heroImageFetcher: TotusCachedHeroImagesOnly())
    }
}

/// The profile's image cache for a site it may never have been to. Nothing is kept until the profile's history has
/// the site's host: the letter shown before must not stand in for the site's own icon once the profile visits it.
struct TotusVisitedHostImageCache: SiteImageCache {
    let cache: SiteImageCache
    let siteURL: URL
    let scope: SiteImageScope
    let stores: TotusSiteImageStores

    func getImage(cacheKey: String, type: SiteImageType) async throws -> UIImage {
        try await cache.getImage(cacheKey: cacheKey, type: type)
    }

    nonisolated func getImageFromMemory(cacheKey: String, type: SiteImageType) -> UIImage? {
        cache.getImageFromMemory(cacheKey: cacheKey, type: type)
    }

    func cacheImage(image: UIImage, cacheKey: String, type: SiteImageType) async {
        guard await stores.hasVisited(siteURL, scope: scope) else { return }
        await cache.cacheImage(image: image, cacheKey: cacheKey, type: type)
    }

    func clear() async {
        await cache.clear()
    }
}

/// Downloads a favicon only once the profile's history has the host of the site it is shown for.
struct TotusVisitedHostFaviconFetcher: FaviconFetcher {
    let siteURL: URL
    let scope: SiteImageScope
    let stores: TotusSiteImageStores
    let fetcher: FaviconFetcher

    func fetchFavicon(from imageURL: URL, imageDownloader: SiteImageDownloader) async throws -> UIImage {
        guard await stores.hasVisited(siteURL, scope: scope) else {
            throw SiteImageError.unableToDownloadImage("The profile has not visited the site")
        }
        return try await fetcher.fetchFavicon(from: imageURL, imageDownloader: imageDownloader)
    }
}

/// Reads no page: the hero image of a site the profile may never have been to only comes from the cache.
struct TotusCachedHeroImagesOnly: HeroImageFetcher {
    func fetchHeroImage(from siteURL: URL,
                        metadataProvider: LPMetadataProvider,
                        network: HTMLDataRequest) async throws -> UIImage {
        throw SiteImageError.noHeroImage
    }
}
#endif
