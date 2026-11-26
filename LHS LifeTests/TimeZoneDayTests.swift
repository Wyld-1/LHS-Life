//
//  TimeZoneDayTests.swift
//  LHS LifeTests
//
//  A day's key has to name the device's own day. The key used to be pinned
//  to Pacific while the grid's days were the device's midnights, so in
//  Montana every day showed the day before's schedule (Mondays empty,
//  Tuesdays with Monday's). The rest of the suite runs on a Pacific Mac,
//  where the two always agree, so these switch zones themselves.
//

import XCTest
@testable import LHS_Life

final class TimeZoneDayTests: XCTestCase {

    private let zones = ["America/Denver", "America/New_York", "Pacific/Honolulu",
                         "America/Los_Angeles", "Europe/London"]
    private var savedZone: TimeZone!

    override func setUp() {
        super.setUp()
        savedZone = NSTimeZone.default
    }

    override func tearDown() {
        NSTimeZone.default = savedZone
        super.tearDown()
    }

    func test_isoDay_namesTheDevicesDay() {
        for id in zones {
            NSTimeZone.default = TimeZone(identifier: id)!
            let cal = Calendar.current
            let midnight = cal.date(from: DateComponents(year: 2026, month: 11, day: 30))!
            let lateNight = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 30))!
            XCTAssertEqual(DateFormatter.isoDay.string(from: midnight), "2026-11-30", id)
            XCTAssertEqual(DateFormatter.isoDay.string(from: lateNight), "2026-11-30", id)
        }
    }

    func test_isoDay_roundTripsToTheDevicesMidnight() {
        for id in zones {
            NSTimeZone.default = TimeZone(identifier: id)!
            let parsed = DateFormatter.isoDay.date(from: "2026-12-01")
            XCTAssertEqual(parsed, Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1)), id)
        }
    }

    /// An all-day event is a date, not a moment at the school: it keys to
    /// its own date wherever the phone is.
    func test_allDayEvent_keysToItsOwnDateAnywhere() throws {
        for id in zones {
            NSTimeZone.default = TimeZone(identifier: id)!
            let raw = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:allday\r\nSUMMARY:Regular Schedule\r\n"
                + "DTSTART;VALUE=DATE:20261130\r\nDTEND;VALUE=DATE:20261201\r\nEND:VEVENT\r\nEND:VCALENDAR"
            let event = try XCTUnwrap(ICalParser.parse(raw).first)
            XCTAssertEqual(DateFormatter.isoDay.string(from: event.startDate), "2026-11-30", id)
        }
    }

    /// The worker's day stays Pacific, whatever the phone's zone.
    func test_bellReport_dayIsPacific() {
        NSTimeZone.default = TimeZone(identifier: "Asia/Tokyo")!
        // 8:00 AM Pacific on Nov 30 is already Dec 1 in Tokyo.
        let bell = makeDate(year: 2026, month: 11, day: 30, hour: 8, minute: 0)
        XCTAssertEqual(DateFormatter.isoDay.string(from: bell), "2026-12-01")
        XCTAssertEqual(BellReporter.pacificDay.string(from: bell), "2026-11-30")
    }
}
