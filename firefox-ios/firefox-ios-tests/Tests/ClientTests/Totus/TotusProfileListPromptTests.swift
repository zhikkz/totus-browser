// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Shared
import XCTest

@testable import Client

final class TotusProfileListPromptTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        await DependencyHelperMock().bootstrapDependencies()
    }

    override func tearDown() async throws {
        DependencyHelperMock().reset()
        try await super.tearDown()
    }

    func testState_afterAFailedLoad_followsTheErrorAndWhetherTheDeviceWasUnlocked() {
        let newer = TotusProfileListError.newerVersion(TotusProfileList.currentVersion + 1)
        XCTAssertEqual(TotusProfileListState.failed(with: newer, protectedDataAvailable: true), .newerVersion)
        XCTAssertEqual(TotusProfileListState.failed(with: newer, protectedDataAvailable: false), .newerVersion)
        let corrupt = CocoaError(.fileReadCorruptFile)
        XCTAssertEqual(TotusProfileListState.failed(with: corrupt, protectedDataAvailable: true), .damaged)
        XCTAssertEqual(TotusProfileListState.failed(with: corrupt, protectedDataAvailable: false), .waitingForUnlock)
        XCTAssertEqual(TotusProfileListState.failed(with: TotusProfileListError.unknownVersion(0),
                                                    protectedDataAvailable: true), .damaged)
    }

    func testPrompt_offersRetryForANewerList_andRetryOrResetForADamagedOne() throws {
        let newer = try XCTUnwrap(TotusProfileListPrompt(state: .newerVersion))
        XCTAssertEqual(newer.message, TotusStrings.ProfileList.newerVersion)
        XCTAssertEqual(newer.actions, [.retry])

        let damaged = try XCTUnwrap(TotusProfileListPrompt(state: .damaged))
        XCTAssertEqual(damaged.message, TotusStrings.ProfileList.damaged)
        XCTAssertEqual(damaged.actions, [.retry, .reset])
    }

    func testPrompt_isNotShownWhileWaitingForTheFirstUnlockOrOnceReady() {
        XCTAssertNil(TotusProfileListPrompt(state: .waitingForUnlock))
        XCTAssertNil(TotusProfileListPrompt(state: .notLoaded))
        XCTAssertNil(TotusProfileListPrompt(state: .ready))
    }

    func testBlockedPage_explainsEachStateAndOpensThePageOnceReady() {
        XCTAssertNil(TotusProfileListBlockedPage.error(for: .ready))
        for state in [TotusProfileListState.notLoaded, .waitingForUnlock, .newerVersion, .damaged] {
            let error = TotusProfileListBlockedPage.error(for: state)
            XCTAssertEqual(error?.domain, TotusProfileListBlockedPage.errorDomain)
            XCTAssertFalse(TotusProfileListBlockedPage.content(for: state).opensOriginalPage)
        }
        XCTAssertEqual(TotusProfileListBlockedPage.content(for: .waitingForUnlock).message,
                       TotusStrings.ProfileList.pageWaiting)
        XCTAssertEqual(TotusProfileListBlockedPage.content(for: .newerVersion).message,
                       TotusStrings.ProfileList.newerVersion)
        XCTAssertEqual(TotusProfileListBlockedPage.content(for: .damaged).message,
                       TotusStrings.ProfileList.pageDamaged)
        XCTAssertTrue(TotusProfileListBlockedPage.content(for: .ready).opensOriginalPage)
    }

    @MainActor
    func testErrorPage_ofABlockedPage_opensTheOriginalOnceTheListIsReady() throws {
        XCTAssertEqual(TotusProfileManager.shared.listState, .ready, "Unit tests start the manager with a list")
        var components = try XCTUnwrap(URLComponents(string: "\(InternalURL.baseUrl)/\(ErrorPageHandler.path)"))
        components.queryItems = [
            URLQueryItem(name: InternalURL.Param.url.rawValue, value: "https://example.com/"),
            URLQueryItem(name: "code", value: "1"),
            URLQueryItem(name: "domain", value: TotusProfileListBlockedPage.errorDomain),
            URLQueryItem(name: "description", value: TotusStrings.ProfileList.pageTitle),
        ]
        let request = URLRequest(url: try XCTUnwrap(components.url))
        let (_, data) = try XCTUnwrap(ErrorPageHandler().responseForErrorWebPage(request: request))
        let html = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(html.contains("<script>reloader()</script>"))
        XCTAssertFalse(html.contains(TotusProfileListBlockedPage.errorDomain), "The domain is not shown as text")
    }
}
