// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MozillaAppServices
import Storage
import XCTest

@testable import Client

final class TotusProfileLibrariesTests: XCTestCase {
    private var profile: MockProfile!
    private var libraries: TotusProfileLibraries!
    private var databases: TotusProfilePlaces!
    private var stores: TotusProfileLibraryStores!
    private var work = TotusProfile(name: "Work", color: .blue)

    override func setUp() {
        super.setUp()
        profile = makeProfile()
        libraries = TotusProfileLibraries()
        databases = TotusProfilePlaces(notificationCenter: NotificationCenter())
        stores = TotusProfileLibraryStores(notificationCenter: NotificationCenter())
        work = TotusProfile(name: "Work", color: .blue)
        libraries.update(with: [work])
        let databases = databases!
        let stores = stores!
        addTeardownBlock {
            databases.suspend()
            stores.suspend()
        }
    }

    override func tearDown() {
        profile = nil
        libraries = nil
        databases = nil
        stores = nil
        super.tearDown()
    }

    // MARK: - Owners

    func testOwner_isTheProfileItselfUnlessItSharesTheDefaultProfiles() {
        let sharing = TotusProfile(name: "Home", color: .green, sharesBookmarks: true)
        var home = TotusProfile.makeDefault()
        home.sharesBookmarks = true
        libraries.update(with: [home, work, sharing])

        XCTAssertNil(libraries.owner(forProfile: nil))
        XCTAssertNil(libraries.owner(forProfile: TotusProfile.defaultID))
        XCTAssertEqual(libraries.owner(forProfile: work.id), work.id)
        XCTAssertNil(libraries.owner(forProfile: sharing.id))
        XCTAssertTrue(libraries.hasOwnLibrary(work.id))
        XCTAssertFalse(libraries.hasOwnLibrary(sharing.id))
        XCTAssertFalse(libraries.hasOwnLibrary(nil))
    }

    func testOwner_followsTheSettingWhenItChanges() {
        work.sharesBookmarks = true
        libraries.update(with: [work])
        XCTAssertNil(libraries.owner(forProfile: work.id))

        work.sharesBookmarks = false
        libraries.update(with: [work])
        XCTAssertEqual(libraries.owner(forProfile: work.id), work.id)
    }

    // MARK: - Bookmarks

    func testBookmarks_ofASeparateProfile_startEmptyAndStayOutOfTheDefaultProfiles() throws {
        let own = bookmarks(of: work.id)
        XCTAssertFalse(own === profile.places)
        XCTAssertEqual(isBookmarked("https://home.example/", in: own), false)

        XCTAssertTrue(profile.places.createBookmark(parentGUID: BookmarkRoots.MobileFolderGUID,
                                                    url: "https://home.example/",
                                                    title: "Home",
                                                    position: nil).value.isSuccess)
        XCTAssertTrue(own.createBookmark(parentGUID: BookmarkRoots.MobileFolderGUID,
                                         url: "https://work.example/",
                                         title: "Work",
                                         position: nil).value.isSuccess)

        XCTAssertEqual(isBookmarked("https://home.example/", in: own), false)
        XCTAssertEqual(isBookmarked("https://work.example/", in: profile.places), false)
        XCTAssertEqual(isBookmarked("https://work.example/", in: own), true)
    }

    func testBookmarks_whileSharing_areTheDefaultProfiles_andTheOwnComeBackAfterwards() {
        let own = bookmarks(of: work.id)
        XCTAssertTrue(own.createBookmark(parentGUID: BookmarkRoots.MobileFolderGUID,
                                         url: "https://work.example/",
                                         title: "Work",
                                         position: nil).value.isSuccess)

        work.sharesBookmarks = true
        libraries.update(with: [work])
        XCTAssertTrue(bookmarks(of: work.id) === profile.places)
        XCTAssertEqual(isBookmarked("https://work.example/", in: bookmarks(of: work.id)), false, "Nothing is merged")

        work.sharesBookmarks = false
        libraries.update(with: [work])
        XCTAssertEqual(isBookmarked("https://work.example/", in: bookmarks(of: work.id)), true)
    }

    func testBookmarks_ofTheDefaultProfile_areTheAppsOwn() {
        XCTAssertTrue(bookmarks(of: nil) === profile.places)
        XCTAssertTrue(bookmarks(of: TotusProfile.defaultID) === profile.places)
    }

    // MARK: - Pinned sites and reading list

    func testPinnedSites_followTheSetting() {
        let site = Site.createBasicSite(url: "https://work.example/", title: "Work")
        let pinned = TotusProfilePinnedSites(profile: profile, profileID: work.id, libraries: libraries, stores: stores)
        XCTAssertTrue(pinned.addPinnedTopSite(site).value.isSuccess)

        XCTAssertEqual(pinned.isPinnedTopSite(site.url).value.successValue, true)
        XCTAssertEqual(profile.pinnedSites.isPinnedTopSite(site.url).value.successValue, false)

        work.sharesBookmarks = true
        libraries.update(with: [work])
        XCTAssertEqual(pinned.isPinnedTopSite(site.url).value.successValue, false, "It now shows the default's")

        work.sharesBookmarks = false
        libraries.update(with: [work])
        XCTAssertEqual(pinned.isPinnedTopSite(site.url).value.successValue, true)
    }

    func testReadingList_ofASeparateProfile_isItsOwn() {
        let own = profile.totusReadingList(forProfile: work.id, libraries: libraries, stores: stores)
        XCTAssertTrue(own.createRecordWithURL("https://work.example/", title: "Work", addedBy: "Test").value.isSuccess)

        XCTAssertNotNil(own.getRecordWithURL("https://work.example/").value.successValue)
        XCTAssertNil(profile.readingList.getRecordWithURL("https://work.example/").value.successValue)

        work.sharesBookmarks = true
        libraries.update(with: [work])
        let shared = profile.totusReadingList(forProfile: work.id, libraries: libraries, stores: stores)
        XCTAssertNil(shared.getRecordWithURL("https://work.example/").value.successValue)
    }

    // MARK: - Contents

    func testOwnLibraryContents_countWhatTheProfilesOwnLibraryHoldsEvenWhileSharing() async {
        XCTAssertTrue(bookmarks(of: work.id).createBookmark(parentGUID: BookmarkRoots.MobileFolderGUID,
                                                            url: "https://work.example/",
                                                            title: "Work",
                                                            position: nil).value.isSuccess)
        let site = Site.createBasicSite(url: "https://pinned.example/", title: "Pinned")
        XCTAssertTrue(profile.totusPinnedSites(forProfile: work.id, libraries: libraries, stores: stores)
            .addPinnedTopSite(site).value.isSuccess)
        work.sharesBookmarks = true
        libraries.update(with: [work])

        let contents = await profile.totusOwnLibraryContents(ofProfile: work.id, databases: databases, stores: stores)

        XCTAssertEqual(contents, TotusLibraryContents(bookmarks: 1, pinnedSites: 1, readingList: 0))
        let home = await profile.totusOwnLibraryContents(ofProfile: TotusProfile.defaultID,
                                                         databases: databases,
                                                         stores: stores)
        XCTAssertTrue(home.isEmpty, "Deleting a profile never deletes the default profile's library")
    }

    func testRemoveProfile_closesItsDatabasesAndNeverWritesToItsDirectoryAgain() {
        let own = profile.totusReadingList(forProfile: work.id, libraries: libraries, stores: stores)
        XCTAssertTrue(own.createRecordWithURL("https://work.example/", title: "Work", addedBy: "Test").value.isSuccess)
        let directory = TotusProfileFileStore(rootPath: profile.files.rootPath).directory
            .appendingPathComponent(work.id.uuidString, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ReadingList.db").path))

        stores.removeProfile(work.id)
        try? FileManager.default.removeItem(at: directory)
        let later = profile.totusReadingList(forProfile: work.id, libraries: libraries, stores: stores)
        _ = later.createRecordWithURL("https://later.example/", title: "Later", addedBy: "Test").value

        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    // MARK: - Visited hosts

    func testVisitedHosts_areThoseOfTheProfilesOwnHistory() async {
        let history = profile.totusHistory(forProfile: work.id, databases: databases)
        XCTAssertTrue(history.applyObservation(visitObservation: VisitObservation(url: "https://work.example/page",
                                                                                  title: "Page",
                                                                                  visitType: .link)).value.isSuccess)
        let subject = TotusProfileVisitedHosts(profile: profile, databases: databases)

        let visitedInWork = await subject.hasVisited(host: "work.example", inProfile: work.id)
        let visitedInDefault = await subject.hasVisited(host: "work.example", inProfile: nil)
        let otherHost = await subject.hasVisited(host: "www.work.example", inProfile: work.id)

        XCTAssertTrue(visitedInWork)
        XCTAssertFalse(visitedInDefault)
        XCTAssertFalse(otherHost)
    }

    // MARK: - Helpers

    private func bookmarks(of profileID: UUID?) -> RustPlaces {
        profile.totusBookmarks(forProfile: profileID, libraries: libraries, databases: databases)
    }

    private func isBookmarked(_ url: String, in places: RustPlaces) -> Bool? {
        places.isBookmarked(url: url).value.successValue
    }
}
