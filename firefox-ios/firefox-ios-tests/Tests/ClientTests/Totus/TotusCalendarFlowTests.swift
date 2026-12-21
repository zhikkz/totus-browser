// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Shared
import XCTest

@testable import Client

final class TotusCalendarFlowTests: XCTestCase {
    func testCalendarFiles_areHandledInTheAppByDefault() {
        XCTAssertTrue(TotusFeatureFlags(prefs: nil).isEnabled(.calendarFiles))
        let prefs = MockProfilePrefs()
        prefs.setBool(false, forKey: TotusFeatureFlags.key(for: .calendarFiles))
        XCTAssertFalse(TotusFeatureFlags(prefs: prefs).isEnabled(.calendarFiles))
    }

    func testNeedsList_onlyForSeveralEventsOrARepeatRuleThatIsLeftOut() {
        let plain = event(hasUnsupportedRecurrence: false)
        let leftOut = event(hasUnsupportedRecurrence: true)

        XCTAssertFalse(TotusCalendarFlow.needsList([plain]))
        XCTAssertTrue(TotusCalendarFlow.needsList([plain, plain]))
        XCTAssertTrue(TotusCalendarFlow.needsList([leftOut]))
    }

    func testIsSuccess_onlyFor2xx() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/a.ics"))
        for (status, expected) in [(200, true), (204, true), (301, false), (404, false), (500, false)] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            XCTAssertEqual(TotusCalendarFlow.isSuccess(response), expected, "\(status)")
        }
        let plain = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        XCTAssertTrue(TotusCalendarFlow.isSuccess(plain), "A response without a status is not a failure")
    }

    func testFileName_keepsAnICSNameAndOtherwiseUsesCalendarICS() throws {
        let names = [
            "https://example.com/events/meeting.ics": "meeting.ics",
            "https://example.com/events/MEETING.ICS": "MEETING.ICS",
            "https://example.com/calendar?id=4": "calendar.ics",
            "https://example.com/export": "calendar.ics",
            "https://example.com/.ics": "calendar.ics",
        ]
        for (address, expected) in names {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(TotusCalendarFlow.fileName(for: url), expected, address)
        }
    }

    private func event(hasUnsupportedRecurrence: Bool) -> TotusCalendarEvent {
        TotusCalendarEvent(
            title: "Event",
            start: Date(timeIntervalSince1970: 1_765_000_000),
            end: Date(timeIntervalSince1970: 1_765_003_600),
            isAllDay: false,
            timeZone: nil,
            location: nil,
            notes: nil,
            url: nil,
            recurrence: nil,
            hasUnsupportedRecurrence: hasUnsupportedRecurrence
        )
    }
}
