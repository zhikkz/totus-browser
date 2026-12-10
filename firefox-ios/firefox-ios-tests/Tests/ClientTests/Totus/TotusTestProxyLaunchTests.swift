// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import XCTest

@testable import Client

final class TotusTestProxyLaunchTests: XCTestCase {
    func testProxy_readsTheKindHostPortAndCredential() throws {
        let http = try XCTUnwrap(TotusTestProxyLaunch.proxy(from: "http://127.0.0.1:8767"))
        XCTAssertEqual(http.settings, TotusProxySettings(kind: .http, host: "127.0.0.1", port: 8767))
        XCTAssertNil(http.credential)

        let socks = try XCTUnwrap(TotusTestProxyLaunch.proxy(from: "socks5://totus:p%40ss@127.0.0.1:8768"))
        XCTAssertEqual(socks.settings,
                       TotusProxySettings(kind: .socks5, host: "127.0.0.1", port: 8768, hasCredential: true))
        XCTAssertEqual(socks.credential, TotusProxyCredential(username: "totus", password: "p@ss"))
    }

    func testProxy_rejectsAnythingElse() {
        XCTAssertNil(TotusTestProxyLaunch.proxy(from: "ftp://127.0.0.1:21"))
        XCTAssertNil(TotusTestProxyLaunch.proxy(from: "http://127.0.0.1"))
        XCTAssertNil(TotusTestProxyLaunch.proxy(from: "socks5://127.0.0.1:70000"))
        XCTAssertNil(TotusTestProxyLaunch.proxy(from: "not a url"))
    }

    func testApply_givesTheDefaultProfileTheProxy() throws {
        let work = TotusProfile(name: "Work", color: .blue)
        let store = TotusMemoryProfileStore(list: TotusProfileList(profiles: [work]))
        let credentials = TotusMemoryProxyCredentialStore()

        try TotusTestProxyLaunch.apply(arguments: ["-Other", LaunchArguments.TotusTestProxyPrefix
                                                       + "socks5://totus:secret@127.0.0.1:8768"],
                                       store: store,
                                       credentials: credentials)

        XCTAssertEqual(store.list.defaultProfile.proxy,
                       TotusProxySettings(kind: .socks5, host: "127.0.0.1", port: 8768, hasCredential: true))
        XCTAssertNil(store.list.profile(withID: work.id)?.proxy)
        XCTAssertEqual(credentials.credentials[TotusProfile.defaultID],
                       TotusProxyCredential(username: "totus", password: "secret"))
    }

    func testApply_withoutTheArgument_changesNothing() throws {
        let store = TotusMemoryProfileStore()
        try TotusTestProxyLaunch.apply(arguments: ["-Other"], store: store, credentials: TotusMemoryProxyCredentialStore())
        XCTAssertNil(store.list.defaultProfile.proxy)

        XCTAssertThrowsError(try TotusTestProxyLaunch.apply(arguments: [LaunchArguments.TotusTestProxyPrefix + "nope"],
                                                            store: store,
                                                            credentials: TotusMemoryProxyCredentialStore()))
    }
}
