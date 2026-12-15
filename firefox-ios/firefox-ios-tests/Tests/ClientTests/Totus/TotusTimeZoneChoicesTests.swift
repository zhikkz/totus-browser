// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class TotusTimeZoneChoicesTests: XCTestCase {
    private static let english = Locale(identifier: "en_US")
    private static let january = Date(timeIntervalSince1970: 1_767_225_600)
    private static let july = Date(timeIntervalSince1970: 1_782_864_000)

    func testEmptyQuery_listsEveryZoneTheSystemKnowsInOrder() {
        let identifiers = ["Europe/Paris", "Not/AZone", "Asia/Tokyo"]

        XCTAssertEqual(TotusTimeZoneChoices.identifiers(matching: " ", in: identifiers), ["Asia/Tokyo", "Europe/Paris"])
        XCTAssertEqual(TotusTimeZoneChoices.identifiers(matching: ""), TimeZone.knownTimeZoneIdentifiers.sorted())
    }

    func testQuery_matchesTheIdentifierTheCityOrTheName() {
        let choices = { TotusTimeZoneChoices.identifiers(matching: $0, locale: Self.english) }

        XCTAssertTrue(choices("new york").contains("America/New_York"))
        XCTAssertTrue(choices("TOKYO").contains("Asia/Tokyo"))
        XCTAssertTrue(choices("Eastern Time").contains("America/New_York"))
        XCTAssertTrue(choices("sao paulo").contains("America/Sao_Paulo"))
        XCTAssertFalse(choices("tokyo").contains("America/New_York"))
        XCTAssertEqual(choices("no such place"), [])
    }

    func testCity_isTheIdentifiersLastPartWithSpaces() {
        XCTAssertEqual(TotusTimeZoneChoices.city(of: "America/Argentina/Buenos_Aires"), "Buenos Aires")
        XCTAssertEqual(TotusTimeZoneChoices.city(of: "UTC"), "UTC")
    }

    func testOffset_showsHoursAndMinutesAtTheDate() {
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "Asia/Tokyo", at: Self.january), "UTC+9")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "Asia/Kathmandu", at: Self.january), "UTC+5:45")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "America/St_Johns", at: Self.january), "UTC−3:30")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "America/New_York", at: Self.january), "UTC−5")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "America/New_York", at: Self.july), "UTC−4")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "Europe/London", at: Self.january), "UTC")
        XCTAssertEqual(TotusTimeZoneChoices.offset(of: "Not/AZone", at: Self.january), "UTC")
    }
}
