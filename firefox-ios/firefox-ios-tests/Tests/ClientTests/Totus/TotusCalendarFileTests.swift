// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import EventKit
import Foundation
import XCTest

@testable import Client

final class TotusCalendarFileTests: XCTestCase {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai") ?? .current

    func testEvents_readsAnEventInItsTimeZoneWithEscapedAndFoldedText() throws {
        let events = try parse("""
        BEGIN:VCALENDAR
        VERSION:2.0
        PRODID:-//Test//EN
        BEGIN:VTIMEZONE
        TZID:America/New_York
        BEGIN:STANDARD
        DTSTART:19701101T020000
        TZOFFSETFROM:-0400
        TZOFFSETTO:-0500
        END:STANDARD
        END:VTIMEZONE
        BEGIN:VEVENT
        UID:1@example.com
        DTSTART;TZID=America/New_York:20251216T093000
        DTEND;TZID="America/New_York":20251216T103000
        SUMMARY:Team sync\\, weekly
        LOCATION:Room 1\\;A
        DESCRIPTION:Line one\\nLine two that is
          folded onto the next line
        URL:https://example.com/meeting
        BEGIN:VALARM
        TRIGGER:-PT10M
        DESCRIPTION:Reminder
        ACTION:DISPLAY
        END:VALARM
        END:VEVENT
        END:VCALENDAR
        """)

        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(event.title, "Team sync, weekly")
        XCTAssertEqual(event.location, "Room 1;A")
        XCTAssertEqual(event.notes, "Line one\nLine two that is folded onto the next line")
        XCTAssertEqual(event.url?.absoluteString, "https://example.com/meeting")
        XCTAssertEqual(event.start, try date("2025-12-16T14:30:00Z"))
        XCTAssertEqual(event.end, try date("2025-12-16T15:30:00Z"))
        XCTAssertFalse(event.isAllDay)
        XCTAssertEqual(event.timeZone?.identifier, "America/New_York")
        XCTAssertNil(event.recurrence)
        XCTAssertFalse(event.hasUnsupportedRecurrence)
    }

    func testEvents_readsUTCAllDayAndFloatingTimes() throws {
        let events = try parse(calendar(
            event("DTSTART:20250301T080000Z\r\nDURATION:PT1H30M\r\nSUMMARY:UTC"),
            event("DTSTART;VALUE=DATE:20250501\r\nSUMMARY:All day"),
            event("DTSTART:20250601T120000\r\nSUMMARY:Floating")
        ))

        XCTAssertEqual(events.map(\.title), ["UTC", "All day", "Floating"])
        XCTAssertEqual(events[0].start, try date("2025-03-01T08:00:00Z"))
        XCTAssertEqual(events[0].end, try date("2025-03-01T09:30:00Z"))
        XCTAssertNil(events[0].timeZone)

        XCTAssertTrue(events[1].isAllDay)
        XCTAssertEqual(events[1].start, try date("2025-04-30T16:00:00Z"), "Midnight where the device is")
        XCTAssertEqual(events[1].end, try date("2025-05-01T16:00:00Z"))
        XCTAssertNil(events[1].timeZone)

        XCTAssertEqual(events[2].start, try date("2025-06-01T04:00:00Z"), "Noon where the device is")
        XCTAssertEqual(events[2].end, events[2].start)
        XCTAssertNil(events[2].timeZone)
    }

    func testEvents_leavesOutEventsWithoutAUsableStart() throws {
        let events = try parse(calendar(
            event("SUMMARY:No start"),
            event("DTSTART:2025-06-01\r\nSUMMARY:Bad start"),
            event("DTSTART:20250230T100000Z\r\nSUMMARY:No such day"),
            event("DTSTART:20250601T120000Z\r\nDTEND:20250601T110000Z\r\nSUMMARY:Kept")
        ))
        XCTAssertEqual(events.map(\.title), ["Kept"])
        XCTAssertEqual(events.first?.end, events.first?.start, "An end before the start is ignored")
    }

    func testEvents_keepsOnlyWebAddresses() throws {
        let events = try parse(calendar(event("DTSTART:20250601T120000Z\r\nURL:javascript:alert(1)")))
        XCTAssertNil(events.first?.url)
    }

    func testEvents_readsSimpleRepeatRules() throws {
        let events = try parse(calendar(
            event("DTSTART:20250602T090000Z\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=10"),
            event("DTSTART:20250602T090000Z\r\nRRULE:FREQ=DAILY;INTERVAL=2;UNTIL=20250630T000000Z"),
            event("DTSTART:20250602T090000Z\r\nRRULE:FREQ=MONTHLY;BYDAY=1MO"),
            event("DTSTART:20250602T090000Z\r\nRRULE:FREQ=YEARLY;BYMONTH=3"),
            event("DTSTART:20250602T090000Z\r\nRRULE:FREQ=HOURLY")
        ))

        XCTAssertEqual(
            events[0].recurrence,
            TotusCalendarRecurrence(frequency: .weekly, interval: 1, count: 10, until: nil, weekdays: [2, 4])
        )
        XCTAssertEqual(
            events[1].recurrence,
            TotusCalendarRecurrence(
                frequency: .daily,
                interval: 2,
                count: nil,
                until: try date("2025-06-30T00:00:00Z"),
                weekdays: []
            )
        )
        for event in events.dropFirst(2) {
            XCTAssertNil(event.recurrence)
            XCTAssertTrue(event.hasUnsupportedRecurrence, "Added once, and the person is told")
        }
    }

    func testEvents_refusesWhatIsNotACalendarOrHasNoEvents() {
        XCTAssertThrowsError(try parse("<!DOCTYPE html><html></html>")) { error in
            XCTAssertEqual(error as? TotusCalendarFile.Error, .notACalendar)
        }
        XCTAssertThrowsError(try parse(calendar())) { error in
            XCTAssertEqual(error as? TotusCalendarFile.Error, .noEvents)
        }
    }

    func testUnfold_joinsContinuationLinesAfterAnyLineBreak() {
        XCTAssertEqual(TotusCalendarFile.unfold("A:one\r\n two\n\tthree\rB:x\r\n\r\n"), ["A:onetwothree", "B:x"])
    }

    func testDurationSeconds() {
        XCTAssertEqual(TotusCalendarFile.durationSeconds("P1W"), 604_800)
        XCTAssertEqual(TotusCalendarFile.durationSeconds("-PT15M"), -900)
        XCTAssertEqual(TotusCalendarFile.durationSeconds("P1DT2H"), 93_600)
        XCTAssertEqual(TotusCalendarFile.durationSeconds("PT1H30M20S"), 5_420)
        XCTAssertNil(TotusCalendarFile.durationSeconds("PT"))
        XCTAssertNil(TotusCalendarFile.durationSeconds("P1M"), "Months are not durations")
        XCTAssertNil(TotusCalendarFile.durationSeconds("P1H"), "Hours belong after T")
        XCTAssertNil(TotusCalendarFile.durationSeconds("1H"))
    }

    func testUnescape() {
        XCTAssertEqual(TotusCalendarFile.unescape("a\\,b\\;c\\\\d\\Ne"), "a,b;c\\d\ne")
    }

    func testMakeEvent_givesEventKitTheEventAndItsRepeatRule() throws {
        let events = try parse(calendar(
            event("DTSTART;TZID=Europe/Paris:20250602T090000\r\nDTEND;TZID=Europe/Paris:20250602T100000\r\n"
                + "SUMMARY:Standup\r\nLOCATION:Office\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=10")
        ))
        let event = try XCTUnwrap(events.first).makeEvent(in: EKEventStore())

        XCTAssertEqual(event.title, "Standup")
        XCTAssertEqual(event.location, "Office")
        XCTAssertEqual(event.startDate, try date("2025-06-02T07:00:00Z"))
        XCTAssertEqual(event.endDate, try date("2025-06-02T08:00:00Z"))
        XCTAssertEqual(event.timeZone?.identifier, "Europe/Paris")
        let rule = try XCTUnwrap(event.recurrenceRules?.first)
        XCTAssertEqual(rule.frequency, .weekly)
        XCTAssertEqual(rule.interval, 1)
        XCTAssertEqual(rule.daysOfTheWeek?.map(\.dayOfTheWeek), [.monday, .wednesday])
        XCTAssertEqual(rule.recurrenceEnd?.occurrenceCount, 10)
    }

    private func parse(_ text: String) throws -> [TotusCalendarEvent] {
        try TotusCalendarFile.events(from: Data(text.utf8), deviceTimeZone: shanghai)
    }

    private func calendar(_ events: String...) -> String {
        (["BEGIN:VCALENDAR", "VERSION:2.0"] + events + ["END:VCALENDAR"]).joined(separator: "\r\n")
    }

    private func event(_ lines: String) -> String {
        "BEGIN:VEVENT\r\n\(lines)\r\nEND:VEVENT"
    }

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: text))
    }
}
