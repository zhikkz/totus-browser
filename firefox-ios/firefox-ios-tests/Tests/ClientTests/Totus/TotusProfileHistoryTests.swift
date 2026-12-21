// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import MozillaAppServices
import Storage
import UIKit
import XCTest

@testable import Client

final class TotusProfileHistoryTests: XCTestCase {
    private let work = UUID()
    private var profile: MockProfile!
    private var databases: TotusProfilePlaces!
    private var notificationCenter: NotificationCenter!

    override func setUp() {
        super.setUp()
        profile = makeProfile()
        notificationCenter = NotificationCenter()
        databases = TotusProfilePlaces(notificationCenter: notificationCenter)
        let databases = databases!
        addTeardownBlock { databases.suspend() }
    }

    override func tearDown() {
        databases = nil
        notificationCenter = nil
        profile = nil
        super.tearDown()
    }

    // MARK: - Databases

    func testPlaces_forAProfile_isOpenedInItsOwnDirectoryOnce() throws {
        let places = databases.places(forProfile: work, rootPath: profile.files.rootPath)

        XCTAssertTrue(places.isOpen)
        XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL(of: work).path))
        XCTAssertTrue(places === databases.places(forProfile: work, rootPath: profile.files.rootPath))
        XCTAssertFalse(places === profile.places)
    }

    func testDatabases_closeInTheBackgroundAndReopenWhenActive() {
        let places = databases.places(forProfile: work, rootPath: profile.files.rootPath)

        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(places.isOpen)

        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(places.isOpen)

        notificationCenter.post(name: UIApplication.willTerminateNotification, object: nil)
        XCTAssertFalse(places.isOpen)
    }

    func testPlaces_inTheBackground_opensOnlyWhenTheAppIsActive() {
        databases.suspend()

        let places = databases.places(forProfile: work, rootPath: profile.files.rootPath)
        XCTAssertFalse(places.isOpen)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL(of: work).path))

        databases.resume()
        XCTAssertTrue(places.isOpen)
    }

    func testRemoveProfile_closesItsDatabaseAndNeverOpensItAgain() throws {
        let places = databases.places(forProfile: work, rootPath: profile.files.rootPath)

        databases.removeProfile(work)
        try FileManager.default.removeItem(at: databaseURL(of: work).deletingLastPathComponent())
        let later = databases.places(forProfile: work, rootPath: profile.files.rootPath)
        databases.resume()

        XCTAssertFalse(places.isOpen)
        XCTAssertFalse(later.isOpen)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL(of: work).deletingLastPathComponent().path))
        XCTAssertFalse(later.applyObservation(visitObservation: visit("https://example.com/")).value.isSuccess)
    }

    func testTotusHistory_isPlacesForTheDefaultProfileAndItsOwnForTheOthers() {
        XCTAssertTrue(profile.totusHistory(forProfile: nil, databases: databases) === profile.places)
        XCTAssertTrue(profile.totusHistory(forProfile: TotusProfile.defaultID, databases: databases) === profile.places)
        XCTAssertTrue(
            profile.totusHistory(forProfile: work, databases: databases)
                === databases.places(forProfile: work, rootPath: profile.files.rootPath)
        )
    }

    func testVisits_inAProfile_stayOutOfTheDefaultHistory() {
        let history = profile.totusHistory(forProfile: work, databases: databases)

        XCTAssertTrue(history.applyObservation(visitObservation: visit("https://work.example/")).value.isSuccess)
        XCTAssertTrue(profile.places.applyObservation(visitObservation: visit("https://home.example/")).value.isSuccess)

        XCTAssertEqual(urls(in: history), ["https://work.example/"])
        XCTAssertEqual(urls(in: profile.places), ["https://home.example/"])
    }

    // MARK: - Visit recorder

    func testVisitRecorder_recordsEachVisitWithItsProfilesRecorder() {
        var recorders: [UUID?: MockRecordVisitObservationManager] = [:]
        let subject = TotusProfileVisitRecorder { profileID in
            let recorder = MockRecordVisitObservationManager()
            recorders[profileID] = recorder
            return recorder
        }

        subject.recordVisit(visitObservation: visit("https://a.example/"), isPrivateTab: false, profileID: work)
        subject.recordVisit(visitObservation: visit("https://b.example/"), isPrivateTab: false, profileID: work)
        subject.recordVisit(visitObservation: visit("https://c.example/"), isPrivateTab: false)
        subject.recordVisit(visitObservation: visit("https://d.example/"),
                            isPrivateTab: false,
                            profileID: TotusProfile.defaultID)
        subject.resetRecording()

        XCTAssertEqual(recorders.count, 2)
        XCTAssertEqual(recorders[work]?.recordVisitCalled, 2)
        XCTAssertEqual(recorders[nil]?.recordVisitCalled, 2)
        XCTAssertEqual(recorders[nil]?.lastVisitObservation?.url, "https://d.example/")
        XCTAssertEqual(recorders[work]?.resetVisitCalled, 1)
        XCTAssertEqual(recorders[nil]?.resetVisitCalled, 1)
    }

    func testVisitRecorder_recordsTheSamePageInEachProfile() {
        let subject = TotusProfileVisitRecorder { [profile, databases] profileID in
            RecordVisitObservationManager(historyHandler: profile!.totusHistory(forProfile: profileID,
                                                                                databases: databases!))
        }
        let observation = visit("https://example.com/")

        subject.recordVisit(visitObservation: observation, isPrivateTab: false, profileID: nil)
        subject.recordVisit(visitObservation: observation, isPrivateTab: false, profileID: work)

        let workHistory = profile.totusHistory(forProfile: work, databases: databases)
        XCTAssertTrue(waitForURLs(["https://example.com/"], in: workHistory))
        XCTAssertTrue(waitForURLs(["https://example.com/"], in: profile.places))
    }

    // MARK: - Recent searches

    func testActiveProfileHistory_keepsRecentSearchesInTheProfileInFront() {
        let routes = TotusProfileRoutes()
        routes.activeProfileID = work
        let subject = TotusActiveProfileHistory(profile: profile, routes: routes, databases: databases)

        let noted = expectation(description: "search noted")
        subject.noteHistoryMetadata(for: "totus", and: "https://search.example/?q=totus") { _ in noted.fulfill() }
        wait(for: [noted], timeout: 5)

        XCTAssertEqual(searchTerms(in: subject), ["totus"])
        routes.activeProfileID = nil
        XCTAssertEqual(searchTerms(in: subject), [])
    }

    // MARK: - Per-profile values

    func testPerProfile_makesOneValueForEachProfile() {
        let routes = TotusProfileRoutes()
        let values = TotusPerProfile<String>()
        var made: [UUID?] = []
        let make: (UUID?) -> String = { profileID in
            made.append(profileID)
            return profileID?.uuidString ?? "default"
        }

        XCTAssertEqual(values.value(forProfile: TotusProfile.defaultID, make: make), "default")
        XCTAssertEqual(values.valueForActiveProfile(routes: routes, make: make), "default")
        routes.activeProfileID = work
        XCTAssertEqual(values.valueForActiveProfile(routes: routes, make: make), work.uuidString)
        XCTAssertEqual(values.value(forProfile: work, make: make), work.uuidString)

        XCTAssertEqual(made, [nil, work])
        XCTAssertEqual(Set(values.allValues), ["default", work.uuidString])
    }

    // MARK: - Helpers

    private func databaseURL(of profileID: UUID) -> URL {
        URL(fileURLWithPath: profile.files.rootPath)
            .appendingPathComponent(TotusProfileFileStore.directoryName)
            .appendingPathComponent(profileID.uuidString)
            .appendingPathComponent(TotusProfilePlaces.fileName)
    }

    private func visit(_ url: String) -> VisitObservation {
        VisitObservation(url: url, title: "Page", visitType: .link)
    }

    private func urls(in places: RustPlaces) -> [String] {
        let sites = places.getSitesWithBound(limit: 10, offset: 0, excludedTypes: VisitTransitionSet(0)).value
        return sites.successValue?.asArray().map(\.url) ?? []
    }

    /// Visits are written on the database's own queue, after the recorder returns.
    private func waitForURLs(_ expected: [String], in places: RustPlaces) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if urls(in: places) == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return false
    }

    private func searchTerms(in history: TotusActiveProfileHistory) -> [String] {
        let read = expectation(description: "searches read")
        let terms = LockedTerms()
        history.getMostRecentSearchHistoryMetadata(limit: 10) { result in
            terms.set((try? result.get())?.compactMap(\.searchTerm) ?? [])
            read.fulfill()
        }
        wait(for: [read], timeout: 5)
        return terms.value
    }
}

private final class LockedTerms: @unchecked Sendable {
    private let lock = NSLock()
    private var terms: [String] = []

    var value: [String] { lock.withLock { terms } }

    func set(_ terms: [String]) {
        lock.withLock { self.terms = terms }
    }
}
