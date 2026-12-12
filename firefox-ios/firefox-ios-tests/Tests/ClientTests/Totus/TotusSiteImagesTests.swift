// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
import LinkPresentation
import UIKit
import XCTest

@testable import Client
@testable import SiteImageView

final class TotusSiteImagesTests: TabManagerTestsBase {
    private var directory: URL!
    private let image = UIImage(systemName: "star") ?? UIImage()

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    // MARK: - Caches

    func testStores_keepEachProfilesImagesApart() async {
        let subject = TotusSiteImageStores(directory: directory)
        let work = SiteImageScope(profileID: UUID(), isPrivate: false)

        await subject.stores(for: work).imageCache.cacheImage(image: image, cacheKey: "example.com", type: .favicon)

        XCTAssertNotNil(cachedImage(in: subject, for: work))
        XCTAssertNil(cachedImage(in: subject, for: SiteImageScope(profileID: nil, isPrivate: false)))
        XCTAssertNil(cachedImage(in: subject, for: SiteImageScope(profileID: work.profileID, isPrivate: true)))
        XCTAssertNil(cachedImage(in: subject, for: nil))
    }

    func testStores_keepPrivateTabsAndImagesWithoutAProfileInMemory() {
        let subject = TotusSiteImageStores(directory: directory)
        let work = UUID()

        XCTAssertNil(subject.stores(for: SiteImageScope(profileID: work, isPrivate: true)).folder)
        XCTAssertNil(subject.stores(for: nil).folder)
        XCTAssertEqual(subject.stores(for: SiteImageScope(profileID: work, isPrivate: false)).folder,
                       subject.profileDirectory(work))
    }

    func testClear_deletesTheProfilesImagesAndStopsItsOldStoresWriting() async {
        let subject = TotusSiteImageStores(directory: directory)
        let workID = UUID()
        let work = SiteImageScope(profileID: workID, isPrivate: false)
        let old = subject.stores(for: work)
        await old.imageCache.cacheImage(image: image, cacheKey: "example.com", type: .favicon)

        subject.clear(profileID: workID)

        XCTAssertTrue(old.cleared.isSet)
        XCTAssertFalse(FileManager.default.fileExists(atPath: subject.profileDirectory(workID).path))
        await old.imageCache.cacheImage(image: image, cacheKey: "other.com", type: .favicon)
        XCTAssertNil(old.imageCache.getImageFromMemory(cacheKey: "other.com", type: .favicon))
        XCTAssertNil(cachedImage(in: subject, for: work))
    }

    func testClear_keepsOtherProfilesImages() async {
        let subject = TotusSiteImageStores(directory: directory)
        let home = SiteImageScope(profileID: nil, isPrivate: false)
        await subject.stores(for: home).imageCache.cacheImage(image: image, cacheKey: "example.com", type: .favicon)

        subject.clear(profileID: UUID())

        XCTAssertNotNil(cachedImage(in: subject, for: home))
    }

    func testEndPrivateBrowsing_clearsOnlyPrivateTabsImages() async {
        let subject = TotusSiteImageStores(directory: directory)
        let normal = SiteImageScope(profileID: nil, isPrivate: false)
        let privateTabs = SiteImageScope(profileID: nil, isPrivate: true)
        await subject.stores(for: normal).imageCache.cacheImage(image: image, cacheKey: "example.com", type: .favicon)
        await subject.stores(for: privateTabs).imageCache.cacheImage(image: image,
                                                                     cacheKey: "example.com",
                                                                     type: .favicon)

        subject.endPrivateBrowsing()

        XCTAssertNotNil(cachedImage(in: subject, for: normal))
        XCTAssertNil(cachedImage(in: subject, for: privateTabs))
    }

    // MARK: - Requests

    func testDownloader_withoutAProfile_sendsNothing() async {
        let subject = DefaultSiteImageDownloader(totusScope: nil)

        do {
            _ = try await subject.downloadImage(with: URL(string: "https://example.com/favicon.ico")!)
            XCTFail("An image was downloaded without a profile")
        } catch {
            XCTAssertEqual(error as? SiteImageError,
                           .unableToDownloadImage("No profile to download for"))
        }
    }

    func testPageRequest_withoutAProfile_sendsNothing() async {
        let subject = DefaultHTMLDataRequest(totusScope: nil)

        do {
            _ = try await subject.fetchDataForURL(URL(string: "https://example.com")!)
            XCTFail("A page was read without a profile")
        } catch {
            XCTAssertEqual(error as? SiteImageError, .invalidHTML)
        }
    }

    func testRequestKey_separatesTheSameSiteInTwoProfiles() {
        let url = URL(string: "https://example.com")!
        let work = SiteImageModel(id: UUID(),
                                  imageType: .favicon,
                                  siteURL: url,
                                  totusScope: SiteImageScope(profileID: UUID(), isPrivate: false))
        let home = SiteImageModel(id: UUID(),
                                  imageType: .favicon,
                                  siteURL: url,
                                  totusScope: SiteImageScope(profileID: nil, isPrivate: false))
        let none = SiteImageModel(id: UUID(), imageType: .favicon, siteURL: url)

        XCTAssertEqual(work.cacheKey, home.cacheKey)
        XCTAssertEqual(Set([work.totusRequestKey, home.totusRequestKey, none.totusRequestKey]).count, 3)
    }

    func testRequestKey_separatesSitesNotVisitedFromTheTabsOwn() {
        let url = URL(string: "https://example.com")!
        let scope = SiteImageScope(profileID: UUID(), isPrivate: false)
        let tab = SiteImageModel(id: UUID(), imageType: .favicon, siteURL: url, totusScope: scope)
        let bookmark = SiteImageModel(id: UUID(),
                                      imageType: .favicon,
                                      siteURL: url,
                                      totusScope: scope.forSitesNotVisited)

        XCTAssertNotEqual(tab.totusRequestKey, bookmark.totusRequestKey)
        XCTAssertEqual(tab.cacheKey, bookmark.cacheKey, "Both use the profile's cache")
    }

    // MARK: - Sites the profile may never have been to

    func testSiteRoot_keepsOnlyTheSchemeHostAndPort() {
        let bookmark = URL(string: "https://admin.example.com:8443/account/12345?tab=billing#top")!
        XCTAssertEqual(TotusSiteImageStores.siteRoot(of: bookmark)?.absoluteString, "https://admin.example.com:8443/")
        XCTAssertEqual(TotusSiteImageStores.siteRoot(of: URL(string: "http://user:secret@example.com/a")!)?.absoluteString,
                       "http://example.com/")
        XCTAssertNil(TotusSiteImageStores.siteRoot(of: URL(string: "ftp://example.com/a")!))
        XCTAssertNil(TotusSiteImageStores.siteRoot(of: URL(string: "about:blank")!))
    }

    func testStores_withoutAHistoryToAsk_haveVisitedNothing() async {
        let subject = TotusSiteImageStores(directory: directory)
        let visited = await subject.hasVisited(URL(string: "https://example.com")!,
                                               scope: SiteImageScope(profileID: nil, isPrivate: false))
        XCTAssertFalse(visited)
    }

    func testFaviconURL_ofAHostTheProfileNeverVisited_readsNoPage() async {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        stores.setVisitedHosts(FixedVisitedHosts(hosts: [nil: ["admin.example.com"]]))
        let pages = RecordingPageRequest()
        let subject = TotusScopedFaviconURLHandler(stores: stores, network: { _ in pages })

        do {
            _ = try await subject.getFaviconURL(model: bookmark("https://admin.example.com/account/12345", in: work))
            XCTFail("A favicon address was found for a host the profile never visited")
        } catch {
            XCTAssertEqual(error as? SiteImageError, .noFaviconURLFound)
        }
        XCTAssertEqual(pages.requestedURLs, [], "Another profile's visit does not count")
    }

    func testFaviconURL_ofAVisitedHost_readsOnlyTheSiteRootOnce() async throws {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        stores.setVisitedHosts(FixedVisitedHosts(hosts: [work: ["admin.example.com"]]))
        let pages = RecordingPageRequest()
        let subject = TotusScopedFaviconURLHandler(stores: stores, network: { _ in pages })
        let model = bookmark("https://admin.example.com:8443/account/12345?tab=billing", in: work)

        let url = try await subject.getFaviconURL(model: model)
        let again = try await subject.getFaviconURL(model: model)

        XCTAssertEqual(url.absoluteString, "https://admin.example.com:8443/icon.png")
        XCTAssertEqual(again.absoluteString, url.absoluteString)
        XCTAssertEqual(pages.requestedURLs.map(\.absoluteString), ["https://admin.example.com:8443/"])
    }

    func testFaviconURL_inTheProfilesCache_needsNoVisit() async throws {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        let pages = RecordingPageRequest()
        let subject = TotusScopedFaviconURLHandler(stores: stores, network: { _ in pages })
        let model = bookmark("https://admin.example.com/account/12345", in: work)
        let cached = URL(string: "https://admin.example.com/cached.png")!
        await stores.stores(for: model.totusScope).urlCache.cacheURL(cacheKey: model.cacheKey, faviconURL: cached)

        let url = try await subject.getFaviconURL(model: model)

        XCTAssertEqual(url, cached)
        XCTAssertEqual(pages.requestedURLs, [])
    }

    func testFavicon_ofAHostTheProfileNeverVisited_isALetterAndDownloadsNothing() async {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        stores.setVisitedHosts(FixedVisitedHosts(hosts: [:]))
        let favicons = RecordingFaviconFetcher(image: image)
        let subject = TotusScopedImageHandler(stores: stores,
                                              faviconFetcher: favicons,
                                              heroImageFetcher: RecordingHeroImageFetcher())
        let model = bookmark("https://admin.example.com/account/12345",
                             in: work,
                             resource: .remoteURL(url: URL(string: "https://admin.example.com/icon.png")!))

        let favicon = await subject.fetchFavicon(imageModel: model)

        XCTAssertFalse(favicon === image)
        XCTAssertEqual(favicons.requestedURLs, [])
        let cache = stores.stores(for: model.totusScope).imageCache
        let cached = try? await cache.getImage(cacheKey: model.cacheKey, type: .favicon)
        XCTAssertNil(cached, "The letter must not stand in for the site's icon once the profile visits it")
    }

    func testFavicon_ofAVisitedHost_isDownloaded() async {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        stores.setVisitedHosts(FixedVisitedHosts(hosts: [work: ["admin.example.com"]]))
        let favicons = RecordingFaviconFetcher(image: image)
        let subject = TotusScopedImageHandler(stores: stores,
                                              faviconFetcher: favicons,
                                              heroImageFetcher: RecordingHeroImageFetcher())
        let icon = URL(string: "https://admin.example.com/icon.png")!

        let favicon = await subject.fetchFavicon(imageModel: bookmark("https://admin.example.com/account/12345",
                                                                      in: work,
                                                                      resource: .remoteURL(url: icon)))

        XCTAssertTrue(favicon === image)
        XCTAssertEqual(favicons.requestedURLs, [icon])
        let cached = try? await stores.stores(for: SiteImageScope(profileID: work, isPrivate: false))
            .imageCache.getImage(cacheKey: icon.absoluteString, type: .favicon)
        XCTAssertNotNil(cached)
    }

    func testHeroImage_ofASiteNotVisited_comesOnlyFromTheCache() async {
        let work = UUID()
        let stores = TotusSiteImageStores(directory: directory)
        stores.setVisitedHosts(FixedVisitedHosts(hosts: [work: ["admin.example.com"]]))
        let heroImages = RecordingHeroImageFetcher()
        let subject = TotusScopedImageHandler(stores: stores,
                                              faviconFetcher: RecordingFaviconFetcher(image: image),
                                              heroImageFetcher: heroImages)
        let scope = SiteImageScope(profileID: work, isPrivate: false).forSitesNotVisited
        let model = SiteImageModel(id: UUID(),
                                   imageType: .heroImage,
                                   siteURL: URL(string: "https://admin.example.com/account/12345")!,
                                   totusScope: scope)

        do {
            _ = try await subject.fetchHeroImage(imageModel: model)
            XCTFail("A hero image was fetched for a site the profile may never have been to")
        } catch {
            XCTAssertEqual(error as? SiteImageError, .noHeroImage)
        }
        XCTAssertEqual(heroImages.requestedURLs, [])
    }

    // MARK: - Views

    @MainActor
    func testFaviconView_fetchesTheSameSiteAgainForAnotherProfile() {
        let handler = RecordingSiteImageHandler(image: image)
        let subject = FaviconImageView(frame: .zero, imageFetcher: handler, completionHandler: {})
        let work = SiteImageScope(profileID: UUID(), isPrivate: false)
        let home = SiteImageScope(profileID: nil, isPrivate: false)

        subject.setFavicon(FaviconImageViewModel(siteURLString: "https://example.com", totusScope: work))
        subject.setFavicon(FaviconImageViewModel(siteURLString: "https://example.com", totusScope: home))
        subject.setFavicon(FaviconImageViewModel(siteURLString: "https://example.com", totusScope: home))

        XCTAssertEqual(handler.requestedScopes, [work, home])
    }

    @MainActor
    func testTabImageScope_isTheTabsProfileAndMode() {
        let work = UUID()
        let tab = Tab(profile: mockProfile, isPrivate: true, windowUUID: .XCTestDefaultUUID)
        tab.profileID = work

        XCTAssertEqual(tab.totusImageScope, SiteImageScope(profileID: work, isPrivate: true))
    }

    // MARK: - Helpers

    private func bookmark(_ url: String, in profileID: UUID?, resource: SiteResource? = nil) -> SiteImageModel {
        SiteImageModel(id: UUID(),
                       imageType: .favicon,
                       siteURL: URL(string: url)!,
                       siteResource: resource,
                       totusScope: SiteImageScope(profileID: profileID, isPrivate: false).forSitesNotVisited)
    }

    private func cachedImage(in stores: TotusSiteImageStores, for scope: SiteImageScope?) -> UIImage? {
        stores.stores(for: scope).imageCache.getImageFromMemory(cacheKey: "example.com", type: .favicon)
    }
}

/// Records the scope of each image a view asks for, and gives it at once from memory.
private final class RecordingSiteImageHandler: SiteImageHandler, @unchecked Sendable {
    private let image: UIImage
    private(set) var requestedScopes: [SiteImageScope?] = []

    init(image: UIImage) {
        self.image = image
    }

    func getImage(model: SiteImageModel) async -> UIImage {
        image
    }

    func getImageFromMemory(model: SiteImageModel) -> UIImage? {
        requestedScopes.append(model.totusScope)
        return image
    }

    func cacheFaviconURL(siteURL: URL, faviconURL: URL) {}

    func clearAllCaches() {}
}

/// The hosts each profile's history has.
private struct FixedVisitedHosts: TotusVisitedHosts {
    let hosts: [UUID?: Set<String>]

    func hasVisited(host: String, inProfile profileID: UUID?) async -> Bool {
        hosts[profileID]?.contains(host) ?? false
    }
}

/// Records each page it is asked for, and answers with a page that names `/icon.png` as its icon.
private final class RecordingPageRequest: HTMLDataRequest, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var requestedURLs: [URL] { lock.withLock { urls } }

    func fetchDataForURL(_ url: URL) async throws -> Data {
        lock.withLock { urls.append(url) }
        return Data("<html><head><link rel=\"icon\" href=\"/icon.png\"></head><body></body></html>".utf8)
    }
}

/// Records each favicon it is asked to download, and gives `image`.
private final class RecordingFaviconFetcher: FaviconFetcher, @unchecked Sendable {
    private let image: UIImage
    private let lock = NSLock()
    private var urls: [URL] = []

    var requestedURLs: [URL] { lock.withLock { urls } }

    init(image: UIImage) {
        self.image = image
    }

    func fetchFavicon(from imageURL: URL, imageDownloader: SiteImageDownloader) async throws -> UIImage {
        lock.withLock { urls.append(imageURL) }
        return image
    }
}

/// Records each site it is asked for a hero image of, and finds none.
private final class RecordingHeroImageFetcher: HeroImageFetcher, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var requestedURLs: [URL] { lock.withLock { urls } }

    func fetchHeroImage(from siteURL: URL,
                        metadataProvider: LPMetadataProvider,
                        network: HTMLDataRequest) async throws -> UIImage {
        lock.withLock { urls.append(siteURL) }
        throw SiteImageError.noHeroImage
    }
}
