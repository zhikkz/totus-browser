// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import Foundation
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
