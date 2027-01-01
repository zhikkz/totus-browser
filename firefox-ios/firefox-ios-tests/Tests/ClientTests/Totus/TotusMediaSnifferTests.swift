// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

@MainActor
final class TotusMediaSnifferTests: XCTestCase {
    private static let token = "native-token"

    // MARK: - Messages

    func testMessage_readsMediaWithoutTheFragment() throws {
        let message = TotusMediaSniffer.message(from: body(url: "https://media.totus.test/master.m3u8#t=10",
                                                           mimeType: "application/x-mpegurl",
                                                           source: "fetch"),
                                                token: Self.token)

        let url = try XCTUnwrap(URL(string: "https://media.totus.test/master.m3u8"))
        XCTAssertEqual(message, .media(url: url, mimeType: "application/x-mpegurl", source: "fetch"))
    }

    func testMessage_readsMediaSourceAndProtection() {
        XCTAssertEqual(TotusMediaSniffer.message(from: body(type: "mse", url: "", mimeType: "video/mp4"),
                                                 token: Self.token),
                       .mediaSource(mimeType: "video/mp4", source: "element"))
        XCTAssertEqual(TotusMediaSniffer.message(from: body(type: "protected", url: "", keySystem: "com.apple.fps"),
                                                 token: Self.token),
                       .protected(keySystem: "com.apple.fps", source: "element"))
        XCTAssertEqual(TotusMediaSniffer.message(from: ["token": Self.token, "type": "protected"], token: Self.token),
                       .protected(keySystem: nil, source: ""),
                       "Missing fields are empty")
    }

    func testMessage_withoutTheToken_isIgnored() {
        var wrong = body()
        wrong["token"] = "guess"
        var number = body()
        number["token"] = 1
        var missing = body()
        missing["token"] = nil

        for candidate in [wrong, number, missing] {
            XCTAssertNil(TotusMediaSniffer.message(from: candidate, token: Self.token))
        }
        XCTAssertNil(TotusMediaSniffer.message(from: ["token": "", "type": "mse"], token: ""))
    }

    func testMessage_thatIsNotADictionaryOfShortStrings_isIgnored() {
        var cases: [Any] = ["media", [body()], NSNull(), 1]
        for (key, value) in [("url", 1 as Any), ("mimeType", NSNull()), ("keySystem", ["a"]), ("source", true),
                             ("type", 2)] {
            var bad = body()
            bad[key] = value
            cases.append(bad)
        }
        for (key, length) in [("url", 4097), ("mimeType", 256), ("keySystem", 256), ("source", 33)] {
            var long = body()
            long[key] = key == "url" ? "https://media.totus.test/" + String(repeating: "a", count: length) : String(
                repeating: "a",
                count: length
            )
            cases.append(long)
        }

        for (index, candidate) in cases.enumerated() {
            XCTAssertNil(TotusMediaSniffer.message(from: candidate, token: Self.token), "case \(index)")
        }
    }

    func testMessage_mediaOnlyWithAnHTTPOrHTTPSURL() {
        for address in ["", "blob:https://media.totus.test/1", "data:video/mp4;base64,AAAA", "javascript:alert(1)",
                        "file:///private/var/movie.mp4", "movie.mp4"] {
            XCTAssertNil(TotusMediaSniffer.message(from: body(url: address), token: Self.token), address)
        }
        XCTAssertNil(TotusMediaSniffer.message(from: body(type: "segment"), token: Self.token))
        XCTAssertNotNil(TotusMediaSniffer.message(from: body(url: "http://media.totus.test/movie.mp4"), token: Self.token))
    }

    // MARK: - The page's media

    func testReceive_keepsClassifiedMediaAndTellsOfChanges() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let changes = TotusMediaChanges()
        sniffer.onChange = { changes.record($0) }
        let playlist = try XCTUnwrap(URL(string: "https://media.totus.test/master.m3u8"))
        let segment = try XCTUnwrap(URL(string: "https://media.totus.test/segment-1.ts"))

        XCTAssertTrue(sniffer.receive(.media(url: playlist, mimeType: nil, source: "fetch"), isFromMainFrame: false))
        XCTAssertFalse(sniffer.receive(.media(url: segment, mimeType: "video/mp2t", source: "xhr"), isFromMainFrame: true))
        XCTAssertFalse(sniffer.receive(.media(url: playlist, mimeType: nil, source: "resource"), isFromMainFrame: false))
        XCTAssertTrue(sniffer.receive(.mediaSource(mimeType: nil, source: "addSourceBuffer"), isFromMainFrame: true))

        XCTAssertEqual(sniffer.page.candidates,
                       [TotusMediaCandidate(url: playlist, kind: .hls, mimeType: nil, isFromMainFrame: false)])
        XCTAssertTrue(sniffer.page.usesMediaSource)
        XCTAssertEqual(changes.values.count, 2)
        XCTAssertEqual(changes.values.last, sniffer.page)
    }

    func testReceive_protection_dropsTheMediaAndKeepsOutLaterOnes() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))
        sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true)

        XCTAssertTrue(sniffer.receive(.protected(keySystem: nil, source: "encrypted"), isFromMainFrame: false))
        XCTAssertFalse(sniffer.receive(.media(url: movie, mimeType: "video/mp4", source: "fetch"), isFromMainFrame: true))
        XCTAssertFalse(sniffer.receive(.protected(keySystem: "com.widevine.alpha", source: "eme"), isFromMainFrame: true))

        XCTAssertEqual(sniffer.page.protection, "encrypted")
        XCTAssertTrue(sniffer.page.candidates.isEmpty)
    }

    func testPageDidChange_startsOverForTheNewPage() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let changes = TotusMediaChanges()
        sniffer.onChange = { changes.record($0) }
        let pageURL = try XCTUnwrap(URL(string: "https://media.totus.test/watch"))
        sniffer.receive(.protected(keySystem: "com.apple.fps.1_0", source: "requestMediaKeySystemAccess"),
                        isFromMainFrame: true)

        sniffer.pageDidChange(to: pageURL)
        sniffer.pageDidChange(to: nil)

        XCTAssertEqual(sniffer.page, TotusPageMedia())
        XCTAssertNil(sniffer.pageURL)
        XCTAssertEqual(changes.values.count, 2, "Starting over an empty page is no change")
    }

    func testReceiveDocument_aMainFrameVideo_isAddedOnceItsPageCommits() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4#t=10"))
        let plain = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))

        sniffer.receiveDocument(movie, mimeType: "video/mp4", isForMainFrame: true)
        let beforeCommit = sniffer.page
        sniffer.pageDidChange(to: movie)

        XCTAssertEqual(beforeCommit, TotusPageMedia())
        XCTAssertEqual(sniffer.page.candidates,
                       [TotusMediaCandidate(url: plain, kind: .file, mimeType: "video/mp4", isFromMainFrame: true)])
    }

    func testReceiveDocument_aMainFrameVideoWhosePageNeverCommits_isNotAddedToTheNextPage() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))
        let next = try XCTUnwrap(URL(string: "https://media.totus.test/watch"))

        sniffer.receiveDocument(movie, mimeType: "video/mp4", isForMainFrame: true)
        sniffer.pageDidChange(to: next)
        sniffer.pageDidChange(to: movie)

        XCTAssertEqual(sniffer.page, TotusPageMedia())
    }

    func testReceiveDocument_aFrameInsideThePage_isAddedAtOnce() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let playlist = try XCTUnwrap(URL(string: "https://media.totus.test/live/index.m3u8"))

        sniffer.receiveDocument(playlist, mimeType: "application/vnd.apple.mpegurl", isForMainFrame: false)

        XCTAssertEqual(sniffer.page.candidates, [TotusMediaCandidate(url: playlist,
                                                                     kind: .hls,
                                                                     mimeType: "application/vnd.apple.mpegurl",
                                                                     isFromMainFrame: false)])
    }

    func testReceiveDocument_onlyByAMediaTypeOfAnHTTPDocument() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)
        let page = try XCTUnwrap(URL(string: "https://media.totus.test/watch/movie.mp4"))
        let segment = try XCTUnwrap(URL(string: "https://media.totus.test/segment-1"))
        let local = try XCTUnwrap(URL(string: "file:///private/var/movie.mp4"))

        sniffer.receiveDocument(page, mimeType: "text/html", isForMainFrame: false)
        sniffer.receiveDocument(page, mimeType: nil, isForMainFrame: false)
        sniffer.receiveDocument(segment, mimeType: "video/mp2t", isForMainFrame: false)
        sniffer.receiveDocument(local, mimeType: "video/mp4", isForMainFrame: false)
        sniffer.receiveDocument(page, mimeType: "text/html", isForMainFrame: true)
        sniffer.pageDidChange(to: page)

        XCTAssertEqual(sniffer.page, TotusPageMedia())
    }

    // MARK: - The switch in Settings

    func testTurnedOff_keepsNothing() throws {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token, isEnabled: { false })
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))

        let changed = sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true)
        sniffer.receiveDocument(movie, mimeType: "video/mp4", isForMainFrame: false)
        sniffer.receiveDocument(movie, mimeType: "video/mp4", isForMainFrame: true)
        sniffer.pageDidChange(to: movie)

        XCTAssertFalse(changed)
        XCTAssertEqual(sniffer.page, TotusPageMedia())
    }

    func testSettingDidChange_turnedOff_dropsTheMediaAtOnce() throws {
        let setting = TotusMediaSwitch()
        let sniffer = TotusMediaSniffer(nativeToken: Self.token, isEnabled: { setting.isOn })
        let changes = TotusMediaChanges()
        sniffer.onChange = { changes.record($0) }
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))
        sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true)

        sniffer.settingDidChange()
        XCTAssertEqual(sniffer.page.candidates.count, 1, "The switch is still on")

        setting.isOn = false
        sniffer.settingDidChange()

        XCTAssertEqual(sniffer.page, TotusPageMedia())
        XCTAssertEqual(changes.values.count, 2)
        XCTAssertEqual(changes.values.last, TotusPageMedia())
        XCTAssertFalse(sniffer.receive(.media(url: movie, mimeType: nil, source: "fetch"), isFromMainFrame: true))
    }

    func testSettingDidChange_turnedOnAgain_waitsForTheNextPage() throws {
        let setting = TotusMediaSwitch()
        let sniffer = TotusMediaSniffer(nativeToken: Self.token, isEnabled: { setting.isOn })
        let movie = try XCTUnwrap(URL(string: "https://media.totus.test/movie.mp4"))
        let next = try XCTUnwrap(URL(string: "https://media.totus.test/watch"))
        sniffer.receive(.protected(keySystem: nil, source: "encrypted"), isFromMainFrame: true)

        setting.isOn = false
        sniffer.settingDidChange()
        setting.isOn = true
        sniffer.settingDidChange()

        XCTAssertFalse(sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true),
                       "The page that was marked protected is still open")
        sniffer.pageDidChange(to: next)
        XCTAssertTrue(sniffer.receive(.media(url: movie, mimeType: nil, source: "element"), isFromMainFrame: true))
    }

    func testHandlerNames() {
        let sniffer = TotusMediaSniffer(nativeToken: Self.token)

        XCTAssertEqual(sniffer.scriptMessageHandlerNames(), [TotusMediaSniffer.handlerName])
        XCTAssertEqual(TotusMediaSniffer.handlerName, "totusMedia")
        XCTAssertEqual(TotusMediaSniffer.name(), "TotusMediaSniffer")
    }

    // MARK: - Helpers

    private func body(type: String = "media",
                      url: String = "https://media.totus.test/movie.mp4",
                      mimeType: String = "",
                      keySystem: String = "",
                      source: String = "element") -> [String: Any] {
        ["token": Self.token, "type": type, "url": url, "mimeType": mimeType, "keySystem": keySystem, "source": source]
    }
}

@MainActor
private final class TotusMediaSwitch {
    var isOn = true
}

@MainActor
private final class TotusMediaChanges {
    private(set) var values: [TotusPageMedia] = []

    func record(_ media: TotusPageMedia) {
        values.append(media)
    }
}
