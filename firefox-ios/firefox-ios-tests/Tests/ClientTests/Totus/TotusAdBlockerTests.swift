// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest

@testable import Client

@MainActor
final class TotusAdBlockerTests: XCTestCase {
    private var originalFetcher: AdBlockerListFetcherProtocol!
    private var temporaryFiles: [URL] = []

    override func setUp() async throws {
        try await super.setUp()
        let blocker = ContentBlocker.shared
        // The startup chain can wipe the rule store, so it has to finish before a test compiles anything.
        // When this class is the first to use ContentBlocker, the chain compiles every list: over 30 s on CI.
        let deadline = ContinuousClock.now + .seconds(180)
        while !blocker.setupCompleted && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(blocker.setupCompleted, "ContentBlocker's startup did not finish within 180 s")
        originalFetcher = blocker.adBlockerListFetcher
        await removeAllRules()
    }

    override func tearDown() async throws {
        ContentBlocker.shared.adBlockerListFetcher = originalFetcher
        ContentBlocker.totusIsAdBlockingEnabled = nil
        await removeAllRules()
        UserDefaults.standard.removeObject(forKey: ContentBlocker.totusAdBlockerVersionKey)
        temporaryFiles.forEach { try? FileManager.default.removeItem(at: $0) }
        temporaryFiles = []
        originalFetcher = nil
        try await super.tearDown()
    }

    func testAdBlockingIsAvailable() {
        XCTAssertFalse(TotusPolicy.disabledFeatures.contains(.adBlocker))
        XCTAssertFalse(TotusPolicy.disabledFeatures.contains(.adBlockerBadge))
    }

    func testContentBlockerReadsTheBundledList() {
        XCTAssertTrue(originalFetcher is TotusBundledAdBlockerListFetcher)
    }

    func testAppShipsTheListWithItsLicence() throws {
        let url = try XCTUnwrap(TotusBundledAdBlockerList().url)
        let rules = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any]
        XCTAssertGreaterThan(rules?.count ?? 0, 1000)

        let licence = try XCTUnwrap(Bundle.main.url(forResource: "EasyList-LICENSE", withExtension: "md"))
        XCTAssertTrue(try String(contentsOf: licence, encoding: .utf8).contains("The EasyList authors"))
    }

    func testBundledListCompilesInWebKit() async throws {
        let fetched = await TotusBundledAdBlockerListFetcher().fetchAdBlockerListJSON()
        let json = try XCTUnwrap(fetched)
        let store = try XCTUnwrap(WKContentRuleListStore.default())
        let identifier = "totus-test-ad-block"

        let rule = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)

        XCTAssertNotNil(rule)
        try await store.removeContentRuleList(forIdentifier: identifier)
    }

    func testFetcherReadsTheFile() async throws {
        let url = try makeFile(contents: Self.ruleJSON)
        let subject = TotusBundledAdBlockerListFetcher(list: TotusBundledAdBlockerList(url: url))

        let json = await subject.fetchAdBlockerListJSON()

        XCTAssertEqual(json, Self.ruleJSON)
    }

    func testFetcherWithoutFileReturnsNil() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")

        let withoutURL = await TotusBundledAdBlockerListFetcher(list: TotusBundledAdBlockerList(url: nil))
            .fetchAdBlockerListJSON()
        let withMissingFile = await TotusBundledAdBlockerListFetcher(list: TotusBundledAdBlockerList(url: missing))
            .fetchAdBlockerListJSON()

        XCTAssertNil(withoutURL)
        XCTAssertNil(withMissingFile)
    }

    func testVersionCombinesBuildAndFileSize() throws {
        let url = try makeFile(contents: "12345")

        XCTAssertEqual(TotusBundledAdBlockerList(url: url).version(appVersion: "0.1.0", buildNumber: "7"), "0.1.0 (7) 5")
        XCTAssertNil(TotusBundledAdBlockerList(url: nil).version(appVersion: "0.1.0", buildNumber: "7"))
    }

    func testCompileIfNeeded_compilesOncePerVersion() async {
        let fetcher = MockAdBlockerListFetcher(jsonToReturn: Self.ruleJSON)
        ContentBlocker.shared.adBlockerListFetcher = fetcher

        let first = await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v1")
        let isCompiled = await ContentBlocker.shared.totusHasContentRuleList(ASAdBlockerListFetcher.adBlockerRecordID)
        let second = await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v1")

        XCTAssertTrue(first)
        XCTAssertTrue(isCompiled)
        XCTAssertTrue(second)
        XCTAssertEqual(fetcher.fetchCallCount, 1)
        XCTAssertEqual(UserDefaults.standard.string(forKey: ContentBlocker.totusAdBlockerVersionKey), "v1")

        await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v2")

        XCTAssertEqual(fetcher.fetchCallCount, 2)
        XCTAssertEqual(UserDefaults.standard.string(forKey: ContentBlocker.totusAdBlockerVersionKey), "v2")
    }

    func testCompileIfNeeded_whenRulesAreGone_compilesAgain() async throws {
        let identifier = ASAdBlockerListFetcher.adBlockerRecordID
        ContentBlocker.shared.adBlockerListFetcher = MockAdBlockerListFetcher(jsonToReturn: Self.ruleJSON)
        await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v1")

        // Unlike removeAllRulesInStore, this keeps upstream's cached hash of the list.
        try await XCTUnwrap(WKContentRuleListStore.default()).removeContentRuleList(forIdentifier: identifier)
        XCTAssertNotNil(UserDefaults.standard.string(forKey: identifier))

        let result = await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v1")
        let isCompiled = await ContentBlocker.shared.totusHasContentRuleList(identifier)

        XCTAssertTrue(result)
        XCTAssertTrue(isCompiled)
    }

    func testCompileIfNeeded_withoutList_fails() async {
        ContentBlocker.shared.adBlockerListFetcher = MockAdBlockerListFetcher(jsonToReturn: nil)

        let result = await ContentBlocker.shared.totusCompileBundledAdBlockerListIfNeeded(version: "v1")

        XCTAssertFalse(result)
        XCTAssertNil(UserDefaults.standard.string(forKey: ContentBlocker.totusAdBlockerVersionKey))
    }

    func testSetupDidComplete_whenAdBlockingIsOff_compilesNothing() {
        let fetcher = MockAdBlockerListFetcher(jsonToReturn: Self.ruleJSON)
        ContentBlocker.shared.adBlockerListFetcher = fetcher

        XCTAssertNil(ContentBlocker.shared.totusSetupDidComplete())
        ContentBlocker.totusIsAdBlockingEnabled = { false }
        XCTAssertNil(ContentBlocker.shared.totusSetupDidComplete())
        XCTAssertEqual(fetcher.fetchCallCount, 0)
    }

    func testSetupDidComplete_whenAdBlockingIsOn_compilesTheList() async throws {
        ContentBlocker.shared.adBlockerListFetcher = MockAdBlockerListFetcher(jsonToReturn: Self.ruleJSON)
        ContentBlocker.totusIsAdBlockingEnabled = { true }

        let task = try XCTUnwrap(ContentBlocker.shared.totusSetupDidComplete())
        await task.value

        let isCompiled = await ContentBlocker.shared.totusHasContentRuleList(ASAdBlockerListFetcher.adBlockerRecordID)
        XCTAssertTrue(isCompiled)
    }

    private func makeFile(contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        temporaryFiles.append(url)
        return url
    }

    private func removeAllRules() async {
        let expectation = XCTestExpectation(description: "rules removed")
        ContentBlocker.shared.removeAllRulesInStore { expectation.fulfill() }
        await fulfillment(of: [expectation], timeout: 10)
    }

    private static let ruleJSON = """
    [{"trigger":{"url-filter":".*totus-test-ads.*"},"action":{"type":"block"}}]
    """
}
