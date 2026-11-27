//
//  DayOverrideTests.swift
//  LHS LifeTests
//
//  Day fixes from the dashboard (/overrides.json, DayOverrideStore): they beat
//  whatever the app read from the La Salle calendar, for everyone, and their
//  events join the calendar's. The JSON here
//  is what the Worker's /overrides.json returns.
//

import XCTest
@testable import LHS_Life

@MainActor
final class DayOverrideTests: XCTestCase {

    private let json = """
    {"version":1,"updated":"2026-12-01T17:00:00.000Z","days":{
      "2026-12-17":{"bells":"fixed","schedules":{
          "all":{"type":"Finals","periods":[
            {"name":"Period 3","start":"09:05","end":"10:35"},
            {"name":"Break","start":"10:35","end":"10:50"},
            {"name":"Period 4","start":"10:55","end":"12:25"}]}},
        "events":[
          {"id":"e1","title":"Hot cocoa","allDay":false,"start":"12:30","end":"12:50","location":"Commons","notes":"","category":"Student Activities"},
          {"id":"e2","title":"Ugly sweater day","allDay":true,"location":"","notes":"Wear one","category":"Nope"}],
        "note":"Dates in the table were a day late","updated":"2026-12-01T17:00:00.000Z"},
      "2026-12-18":{"bells":"none","events":[],"note":"","updated":"2026-12-01T17:00:00.000Z"},
      "2026-12-16":{"bells":"posted","events":[{"id":"e1","title":"Pep rally","allDay":true}],"note":"","updated":"x"}
    }}
    """

    private func fixes() throws -> [String: DayOverride] {
        try JSONDecoder().decode(DayOverrides.self, from: Data(json.utf8)).days
    }

    private func finalsEvents() throws -> [SchoolEvent] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "finals-2026-12", withExtension: "ics"))
        return try ICalParser.parse(String(contentsOf: url, encoding: .utf8))
    }

    private func names(_ s: BellSchedule?) -> [String] { (s?.periods ?? []).map(\.name) }

    func test_fixedDay_beatsTheCalendar_forEveryone() throws {
        let events = try finalsEvents()
        for year in [2027, 2028, 2030] {
            let r = ScheduleResolver.resolve(events: events, graduationYear: year, overrides: try fixes())
            XCTAssertEqual(names(r.schedules["2026-12-17"]), ["Period 3", "Break", "Period 4"], "class of \(year)")
            XCTAssertEqual(r.schedules["2026-12-17"]?.scheduleType, .finals)
            XCTAssertEqual(r.schedules["2026-12-17"]?.periods.first?.startTime.hour, 9)
            // "posted" keeps the calendar's own reading.
            XCTAssertEqual(names(r.schedules["2026-12-16"]), ["Period 1", "Break", "Period 2"])
        }
    }

    func test_noClasses_clearsTheDay_andAnUnreadableDay() throws {
        let events = try finalsEvents()
        // Period 7's time gone: the whole table reads as unreadable...
        let broken = try ICalParser.parse(String(contentsOf: XCTUnwrap(Bundle(for: Self.self)
            .url(forResource: "finals-2026-12", withExtension: "ics")), encoding: .utf8)
            .replacingOccurrences(of: "1:00-2:30", with: ""))
        let before = ScheduleResolver.resolve(events: broken, graduationYear: 2028)
        XCTAssertNotNil(before.unreadable["2026-12-17"])
        // ...until the dashboard fixes it: Dec 17 fixed, Dec 18 no classes.
        let after = ScheduleResolver.resolve(events: broken, graduationYear: 2028, overrides: try fixes())
        XCTAssertNil(after.unreadable["2026-12-17"])
        XCTAssertNotNil(after.schedules["2026-12-17"])
        XCTAssertNil(after.unreadable["2026-12-18"])
        XCTAssertNil(after.schedules["2026-12-18"])
        XCTAssertNotNil(after.unreadable["2026-12-16"], "a fix that only adds events leaves the bells to the calendar")
        // And on the readable feed, "none" takes away a schedule that read fine.
        XCTAssertNil(ScheduleResolver.resolve(events: events, graduationYear: 2028, overrides: try fixes()).schedules["2026-12-18"])
    }

    func test_aFixThatFailsTheChecks_isIgnored() throws {
        let bad = try JSONDecoder().decode(DayOverrides.self, from: Data("""
        {"days":{"2026-12-17":{"bells":"fixed","schedules":{"all":{"type":"Finals","periods":[
          {"name":"Period 3","start":"09:05","end":"10:35"},{"name":"Period 4","start":"10:00","end":"11:00"}]}}}}}
        """.utf8)).days
        let r = ScheduleResolver.resolve(events: try finalsEvents(), graduationYear: 2028, overrides: bad)
        XCTAssertEqual(names(r.schedules["2026-12-17"]), ["Period 3", "Break", "Period 4", "Lunch", "Period 7"],
                       "the calendar's reading stands")
    }

    func test_addedEvents_becomeCalendarEvents() throws {
        let fix = try XCTUnwrap(try fixes()["2026-12-17"])
        let events = fix.schoolEvents(on: "2026-12-17")
        XCTAssertEqual(events.map(\.title), ["Hot cocoa", "Ugly sweater day"])
        let cocoa = events[0]
        XCTAssertFalse(cocoa.isAllDay)
        XCTAssertEqual(cocoa.startDate, makeDate(year: 2026, month: 12, day: 17, hour: 12, minute: 30), "school time")
        XCTAssertEqual(cocoa.endDate, makeDate(year: 2026, month: 12, day: 17, hour: 12, minute: 50))
        XCTAssertEqual(cocoa.location, "Commons")
        XCTAssertNil(cocoa.description, "empty notes are no description")
        XCTAssertEqual(cocoa.category, .studentActivities)
        XCTAssertEqual(cocoa.id, "dashboard-2026-12-17-e1")
        let sweater = events[1]
        XCTAssertTrue(sweater.isAllDay)
        XCTAssertEqual(sweater.dayKey, "2026-12-17")
        XCTAssertEqual(sweater.description, "Wear one")
        XCTAssertEqual(sweater.category, .studentActivities, "an unknown category falls back")
        XCTAssertFalse(sweater.hasBellSchedule)
    }

    /// Hiding is per day and display only: the bells still read from the
    /// postings, and the same event on another day stays.
    func test_hiddenEvents_leaveWhatStudentsSee_notTheBells() throws {
        let events = try finalsEvents()
        let thursday = try XCTUnwrap(events.first { $0.dayKey == "2026-12-17" })
        let fixes = try JSONDecoder().decode(DayOverrides.self, from: Data("""
        {"days":{"2026-12-17":{"bells":"posted","events":[],"hidden":["\(thursday.id)","not-a-real-uid"]}}}
        """.utf8)).days
        let visible = DayOverride.visible(events, fixes: fixes)
        XCTAssertEqual(visible.count, events.count - 1)
        XCTAssertFalse(visible.contains { $0.id == thursday.id })
        XCTAssertEqual(names(ScheduleResolver.resolve(events: events, graduationYear: 2028, overrides: fixes).schedules["2026-12-17"]),
                       ["Period 3", "Break", "Period 4", "Lunch", "Period 7"], "bells are read from every posting")
        // The same ID on a different day isn't hidden.
        let elsewhere = try JSONDecoder().decode(DayOverrides.self, from: Data("""
        {"days":{"2026-12-18":{"bells":"posted","hidden":["\(thursday.id)"]}}}
        """.utf8)).days
        XCTAssertEqual(DayOverride.visible(events, fixes: elsewhere).count, events.count)
    }
}
