//
//  FinalExamTests.swift
//  LHS LifeTests
//
//  December 2026's finals, as posted (Fixtures/finals-2026-12.ics, contacts
//  removed). Each of the three days' events carries the same table of all
//  three days, with one time column down the left. The app read only the
//  first day's column of each and showed Periods 1 and 2 every day. Two of
//  the three tables also have every date one day late ("Wed., Dec. 17"),
//  which the weekday corrects.
//

import XCTest
@testable import LHS_Life

final class FinalExamTests: XCTestCase {

    private func resolved(_ edit: (String) -> String = { $0 }) throws -> ResolvedSchedules {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "finals-2026-12", withExtension: "ics"))
        let events = try ICalParser.parse(edit(String(contentsOf: url, encoding: .utf8)))
        XCTAssertEqual(events.count, 3)
        return ScheduleResolver.resolve(events: events, graduationYear: 2028,
                                        referenceDate: makeDate(year: 2026, month: 12, day: 1, hour: 12, minute: 0))
    }

    private func rows(_ s: BellSchedule?) -> [String] {
        (s?.periods ?? []).map {
            String(format: "%@ %d:%02d-%d:%02d", $0.name,
                   $0.startTime.hour ?? -1, $0.startTime.minute ?? -1,
                   $0.endTime.hour ?? -1, $0.endTime.minute ?? -1)
        }
    }

    func test_eachDayGetsItsOwnColumn() throws {
        let r = try resolved()
        XCTAssertEqual(r.unreadable, [:])
        XCTAssertEqual(r.schedules.keys.sorted(), ["2026-12-16", "2026-12-17", "2026-12-18"])
        XCTAssertTrue(r.schedules.values.allSatisfy { $0.scheduleType == .finals })

        XCTAssertEqual(rows(r.schedules["2026-12-16"]),
                       ["Period 1 9:05-10:35", "Break 10:35-10:50", "Period 2 10:55-12:25"])
        XCTAssertEqual(rows(r.schedules["2026-12-17"]),
                       ["Period 3 9:05-10:35", "Break 10:35-10:50", "Period 4 10:55-12:25",
                        "Lunch 12:25-12:55", "Period 7 13:00-14:30"])
        XCTAssertEqual(rows(r.schedules["2026-12-18"]),
                       ["Period 5 9:05-10:35", "Break 10:35-10:50", "Period 6 10:55-12:25"])
    }

    /// A period the table names that no day reads with times makes every
    /// day of the table unreadable: a slice of it is never shown as the day.
    /// Here Period 7's time is gone, the way Thursday and Friday's were to
    /// the parser before it knew this layout.
    func test_tableMissingAPeriod_isUnreadableNotPartial() throws {
        let r = try resolved { $0.replacingOccurrences(of: "1:00-2:30", with: "") }
        XCTAssertEqual(r.schedules, [:])
        XCTAssertEqual(r.unreadable.keys.sorted(), ["2026-12-16", "2026-12-17", "2026-12-18"])
        XCTAssertEqual(r.unreadable["2026-12-17"]?.reason, "finals table posted periods 1–7, read 1–6")
    }

    /// The date in a header is trusted only when its weekday agrees; a typo'd
    /// date moves to the nearest day with the weekday the header names.
    func test_headerWeekdayCorrectsALateDate() {
        let near = makeDate(year: 2026, month: 12, day: 17, hour: 9, minute: 0)
        func key(_ header: String) -> String? {
            FinalExamParser.dateFromHeader(header, near: near).map { DateFormatter.isoDay.string(from: $0) }
        }
        XCTAssertEqual(key("Wed., Dec. 17"), "2026-12-16")
        XCTAssertEqual(key("Thurs., Dec. 18"), "2026-12-17")
        XCTAssertEqual(key("Fri., Dec. 19"), "2026-12-18")
        XCTAssertEqual(key("Thurs., Dec. 17"), "2026-12-17")
        XCTAssertEqual(key("Dec. 17"), "2026-12-17")       // no weekday: the date stands
        XCTAssertEqual(key("Tues., May 26 Seniors"), "2027-05-25")  // nearest May is next year's
        XCTAssertNil(key("9:05-10:35"))
    }
}
