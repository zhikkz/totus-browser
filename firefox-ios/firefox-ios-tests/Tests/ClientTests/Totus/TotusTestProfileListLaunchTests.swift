// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

final class TotusTestProfileListLaunchTests: XCTestCase {
    func testDamageList_leavesAListThatCannotBeRead() throws {
        let store = try makeStore()

        XCTAssertTrue(try TotusTestProfileListLaunch.damageList(
            arguments: ["-Other", LaunchArguments.TotusTestDamagedProfileList],
            store: store
        ))

        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(TotusProfileListState.failed(with: error, protectedDataAvailable: true), .damaged)
        }
    }

    func testDamageList_withoutTheArgument_changesNothing() throws {
        let store = try makeStore()

        XCTAssertFalse(try TotusTestProfileListLaunch.damageList(arguments: ["-Other"], store: store))

        XCTAssertEqual(try store.load(), .initial)
    }

    /// A store in a new directory, removed after the test, with the initial list.
    private func makeStore() throws -> TotusProfileFileStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotusTestProfileListLaunchTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = TotusProfileFileStore(directory: directory)
        try store.save(.initial)
        return store
    }
}
