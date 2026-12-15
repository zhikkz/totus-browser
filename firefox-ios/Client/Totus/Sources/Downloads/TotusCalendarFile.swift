// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import EventKit
import Foundation

/// A repeat rule from an `.ics` file, kept only when EventKit can say all of it.
struct TotusCalendarRecurrence: Equatable, Sendable {
    enum Frequency: String, Sendable {
        case daily = "DAILY"
        case weekly = "WEEKLY"
        case monthly = "MONTHLY"
        case yearly = "YEARLY"
    }

    let frequency: Frequency
    let interval: Int
    let count: Int?
    let until: Date?
    /// 1 is Sunday, as in `EKWeekday`.
    let weekdays: [Int]
}

/// One event from an `.ics` file (RFC 5545 `VEVENT`).
struct TotusCalendarEvent: Equatable, Sendable {
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    /// The event's own time zone; nil for UTC times and for floating times, which are in the device's time zone.
    let timeZone: TimeZone?
    let location: String?
    let notes: String?
    let url: URL?
    let recurrence: TotusCalendarRecurrence?
    /// The file has a repeat rule that EventKit cannot say, so the event is added once.
    let hasUnsupportedRecurrence: Bool
}

/// Reads the events of an `.ics` file. Events without a usable start are left out.
enum TotusCalendarFile {
    enum Error: Swift.Error, Equatable, Sendable {
        case notACalendar
        case noEvents
    }

    static func events(from data: Data, deviceTimeZone: TimeZone = .current) throws -> [TotusCalendarEvent] {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw Error.notACalendar
        }
        let lines = unfold(text).map(TotusCalendarLine.init)
        guard lines.contains(where: { $0.name == "BEGIN" && $0.value.uppercased() == "VCALENDAR" }) else {
            throw Error.notACalendar
        }
        var events: [TotusCalendarEvent] = []
        var properties: [TotusCalendarLine]?
        var nesting = 0
        for line in lines {
            if line.name == "BEGIN" {
                if line.value.uppercased() == "VEVENT" && properties == nil {
                    properties = []
                } else if properties != nil {
                    nesting += 1
                }
            } else if line.name == "END", properties != nil {
                if nesting > 0 {
                    nesting -= 1
                } else if line.value.uppercased() == "VEVENT" {
                    if let event = event(from: properties ?? [], deviceTimeZone: deviceTimeZone) {
                        events.append(event)
                    }
                    properties = nil
                }
            } else if nesting == 0 {
                properties?.append(line)
            }
        }
        guard !events.isEmpty else { throw Error.noEvents }
        return events
    }

    /// Joins folded lines: a line break followed by a space or a tab continues the line.
    static func unfold(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            if let first = line.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += line.dropFirst()
            } else if !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    private static func event(from lines: [TotusCalendarLine], deviceTimeZone: TimeZone) -> TotusCalendarEvent? {
        func first(_ name: String) -> TotusCalendarLine? { lines.first { $0.name == name } }
        guard let startLine = first("DTSTART"), let start = TotusCalendarDate(startLine, deviceTimeZone: deviceTimeZone)
        else { return nil }

        let end: Date
        if let endLine = first("DTEND"), let parsed = TotusCalendarDate(endLine, deviceTimeZone: deviceTimeZone),
           parsed.date >= start.date {
            end = parsed.date
        } else if let duration = first("DURATION").flatMap({ durationSeconds($0.value) }), duration >= 0 {
            end = start.date.addingTimeInterval(duration)
        } else {
            end = start.isAllDay ? start.date.addingTimeInterval(86_400) : start.date
        }

        let rule = first("RRULE").map { recurrence($0.value, deviceTimeZone: deviceTimeZone) }
        let title = first("SUMMARY").map { unescape($0.value) } ?? ""
        return TotusCalendarEvent(
            title: title,
            start: start.date,
            end: end,
            isAllDay: start.isAllDay,
            timeZone: start.timeZone,
            location: first("LOCATION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
            notes: first("DESCRIPTION").map { unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 },
            url: first("URL").flatMap { webURL($0.value) },
            recurrence: rule ?? nil,
            hasUnsupportedRecurrence: rule.map { $0 == nil } ?? false
        )
    }

    private static func webURL(_ value: String) -> URL? {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return nil }
        return scheme == "http" || scheme == "https" ? url : nil
    }

    /// TEXT values escape backslashes, semicolons, commas and line breaks.
    static func unescape(_ value: String) -> String {
        var result = ""
        var escaping = false
        for character in value {
            if escaping {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// An RFC 5545 duration such as `PT1H30M`, `P1D` or `-P1W`, in seconds.
    static func durationSeconds(_ value: String) -> TimeInterval? {
        var text = Substring(value.uppercased())
        var sign: TimeInterval = 1
        if let first = text.first, first == "+" || first == "-" {
            sign = first == "-" ? -1 : 1
            text = text.dropFirst()
        }
        guard text.first == "P" else { return nil }
        text = text.dropFirst()
        let units: [Character: TimeInterval] = ["W": 604_800, "D": 86_400, "H": 3_600, "M": 60, "S": 1]
        var total: TimeInterval = 0
        var number = ""
        var inTime = false
        var sawValue = false
        for character in text {
            if character == "T" {
                inTime = true
            } else if character.isASCII, character.isNumber {
                number.append(character)
            } else if let unit = units[character], let amount = TimeInterval(number) {
                guard character != "M" || inTime, character != "H" && character != "S" || inTime else { return nil }
                total += amount * unit
                number = ""
                sawValue = true
            } else {
                return nil
            }
        }
        return sawValue && number.isEmpty ? sign * total : nil
    }

    /// The rule, or nil when it uses anything EventKit's simple rules cannot say.
    private static func recurrence(_ value: String, deviceTimeZone: TimeZone) -> TotusCalendarRecurrence? {
        var parts: [String: String] = [:]
        for part in value.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return nil }
            parts[pair[0].uppercased()] = pair[1].uppercased()
        }
        let supported: Set<String> = ["FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "WKST"]
        guard Set(parts.keys).isSubset(of: supported),
              let frequency = parts["FREQ"].flatMap(TotusCalendarRecurrence.Frequency.init(rawValue:)) else { return nil }
        let interval = parts["INTERVAL"].map { Int($0) ?? 0 } ?? 1
        let count = parts["COUNT"].map { Int($0) ?? 0 }
        let until = parts["UNTIL"].map { TotusCalendarDate.date(from: $0, timeZone: deviceTimeZone)?.date }
        guard interval > 0, count.map({ $0 > 0 }) ?? true, until.map({ $0 != nil }) ?? true else { return nil }

        let days = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        let byDay = parts["BYDAY"].map { $0.split(separator: ",").map { days.firstIndex(of: String($0)).map { $0 + 1 } } }
        guard byDay.map({ !$0.isEmpty && !$0.contains(nil) }) ?? true, byDay == nil || frequency == .weekly else {
            return nil
        }
        return TotusCalendarRecurrence(
            frequency: frequency,
            interval: interval,
            count: count,
            until: until ?? nil,
            weekdays: byDay?.compactMap { $0 } ?? []
        )
    }
}

extension TotusCalendarEvent {
    /// The event for `EKEventEditViewController`, where the person checks it and picks the calendar.
    func makeEvent(in store: EKEventStore) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.isAllDay = isAllDay
        event.timeZone = timeZone
        event.location = location
        event.notes = notes
        event.url = url
        if let recurrence {
            let frequency: EKRecurrenceFrequency = switch recurrence.frequency {
            case .daily: .daily
            case .weekly: .weekly
            case .monthly: .monthly
            case .yearly: .yearly
            }
            let end = recurrence.count.map { EKRecurrenceEnd(occurrenceCount: $0) }
                ?? recurrence.until.map { EKRecurrenceEnd(end: $0) }
            let days = recurrence.weekdays.compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } }
            event.recurrenceRules = [EKRecurrenceRule(
                recurrenceWith: frequency,
                interval: recurrence.interval,
                daysOfTheWeek: days.isEmpty ? nil : days,
                daysOfTheMonth: nil,
                monthsOfTheYear: nil,
                weeksOfTheYear: nil,
                daysOfTheYear: nil,
                setPositions: nil,
                end: end
            )]
        }
        return event
    }
}

/// A content line: `NAME;PARAM=VALUE:value`. Parameter values may be quoted and hold `:` or `;`.
private struct TotusCalendarLine {
    let name: String
    let parameters: [String: String]
    let value: String

    init(_ line: String) {
        var head = ""
        var quoted = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "\"" { quoted.toggle() }
            if character == ":" && !quoted { break }
            head.append(character)
            index = line.index(after: index)
        }
        value = index < line.endIndex ? String(line[line.index(after: index)...]) : ""
        let pieces = Self.split(head)
        name = (pieces.first ?? "").uppercased()
        var parameters: [String: String] = [:]
        for piece in pieces.dropFirst() {
            let pair = piece.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            parameters[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        self.parameters = parameters
    }

    private static func split(_ head: String) -> [String] {
        var pieces = [""]
        var quoted = false
        for character in head {
            if character == "\"" { quoted.toggle() }
            if character == ";" && !quoted {
                pieces.append("")
            } else {
                pieces[pieces.count - 1].append(character)
            }
        }
        return pieces
    }
}

/// A DATE or DATE-TIME value, in UTC (`Z`), in its `TZID`, or floating in the device's time zone.
private struct TotusCalendarDate {
    let date: Date
    let isAllDay: Bool
    let timeZone: TimeZone?

    init?(_ line: TotusCalendarLine, deviceTimeZone: TimeZone) {
        let named = line.parameters["TZID"].flatMap { TimeZone(identifier: $0) }
        guard let parsed = Self.date(from: line.value, timeZone: named ?? deviceTimeZone) else { return nil }
        date = parsed.date
        isAllDay = parsed.isAllDay
        timeZone = parsed.isUTC || parsed.isAllDay ? nil : named
    }

    struct Parsed {
        let date: Date
        let isAllDay: Bool
        let isUTC: Bool
    }

    static func date(from value: String, timeZone: TimeZone) -> Parsed? {
        let digits = value.filter { $0.isASCII && $0.isNumber }
        let isUTC = value.uppercased().hasSuffix("Z")
        let isDateOnly = !value.uppercased().contains("T")
        guard (isDateOnly && digits.count == 8 && value.count == 8) || (!isDateOnly && digits.count == 14) else {
            return nil
        }
        let numbers = Array(digits).map { Int(String($0)) ?? 0 }
        func number(_ range: Range<Int>) -> Int { numbers[range].reduce(0) { $0 * 10 + $1 } }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = isUTC ? TimeZone(identifier: "UTC") ?? timeZone : timeZone
        var components = DateComponents(year: number(0..<4), month: number(4..<6), day: number(6..<8))
        if !isDateOnly {
            components.hour = number(8..<10)
            components.minute = number(10..<12)
            components.second = number(12..<14)
        }
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return Parsed(date: date, isAllDay: isDateOnly, isUTC: isUTC)
    }
}
