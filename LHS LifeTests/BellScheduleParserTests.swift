//
//  BellScheduleParserTests.swift
//  LHS LifeTests
//

import XCTest
@testable import LHS_Life

final class BellScheduleParserTests: XCTestCase {

    private let parser = BellScheduleParser()

    // Reference description matching the exact CalendarWiz format
    private let referenceDescription = """
        Regular Schedule | Monday, Tuesday, Friday
        Regular Schedule (1-7)
        First Bell @ 7:55AM | 50 minute classes
        Period
        Begin
        End
        Total
        0
        6:45
        7:45
        60
        1
        8:00
        8:50
        50
        Break
        9:45
        9:55
        10
        3
        10:00
        10:50
        50
        Lunch
        11:45
        12:15
        30
        """

    private func makeEvent(description: String?, title: String = "Regular Schedule") -> SchoolEvent {
        SchoolEvent(id: "test-event", title: title,
                    startDate: makeDate(year: 2026, month: 5, day: 5, hour: 0, minute: 0),
                    endDate: makeDate(year: 2026, month: 5, day: 5, hour: 0, minute: 0),
                    isAllDay: true, location: nil, description: description, htmlDescription: nil,
                    url: nil, category: .schedules)
    }

    /// Second semester 2026-27's Regular postings, as they arrive: an "rn"
    /// line (a \r\n that lost its backslashes) after every value.
    func test_strayRNLines_areIgnored() {
        let clean = parser.parse(from: makeEvent(description: referenceDescription)).first
        let rn = "rn\n" + referenceDescription.components(separatedBy: "\n").joined(separator: "\nrn\n")
        let messy = parser.parse(from: makeEvent(description: rn)).first
        XCTAssertNotNil(messy)
        XCTAssertEqual(messy?.periods, clean?.periods)
    }

    // MARK: 4.1 Parses all periods from reference description

    func test_referenceDescription_parsesAllPeriods() {
        let event = makeEvent(description: referenceDescription)
        let schedule = parser.parse(from: event).first
        XCTAssertNotNil(schedule)
        XCTAssertEqual(schedule?.periods.count, 5)
        XCTAssertEqual(schedule?.periods[0].name, "Period 0")
        XCTAssertEqual(schedule?.periods[1].name, "Period 1")
        XCTAssertEqual(schedule?.periods[2].name, "Break")
        XCTAssertEqual(schedule?.periods[3].name, "Period 3")
        XCTAssertEqual(schedule?.periods[4].name, "Lunch")
    }

    // MARK: 4.2 Period start times parsed correctly

    func test_startTimes_parsedCorrectly() {
        let event = makeEvent(description: referenceDescription)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let p1    = schedule.periods.first { $0.name == "Period 1" }
        let brk   = schedule.periods.first { $0.name == "Break" }
        let lunch = schedule.periods.first { $0.name == "Lunch" }
        XCTAssertEqual(p1?.startTime.hour, 8);    XCTAssertEqual(p1?.startTime.minute, 0)
        XCTAssertEqual(brk?.startTime.hour, 9);   XCTAssertEqual(brk?.startTime.minute, 45)
        XCTAssertEqual(lunch?.startTime.hour, 11); XCTAssertEqual(lunch?.startTime.minute, 45)
    }

    // MARK: 4.3 Period end times parsed correctly

    func test_endTimes_parsedCorrectly() {
        let event = makeEvent(description: referenceDescription)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let p1    = schedule.periods.first { $0.name == "Period 1" }
        let lunch = schedule.periods.first { $0.name == "Lunch" }
        XCTAssertEqual(p1?.endTime.hour, 8);     XCTAssertEqual(p1?.endTime.minute, 50)
        XCTAssertEqual(lunch?.endTime.hour, 12); XCTAssertEqual(lunch?.endTime.minute, 15)
    }

    // MARK: 4.4 Duration computed correctly

    func test_duration_computedCorrectly() {
        let event = makeEvent(description: referenceDescription)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let p1    = schedule.periods.first { $0.name == "Period 1" }
        let lunch = schedule.periods.first { $0.name == "Lunch" }
        XCTAssertEqual(p1?.durationMinutes, 50)
        XCTAssertEqual(lunch?.durationMinutes, 30)
    }

    // MARK: 4.5 Schedule type inferred as regular

    func test_scheduleType_regular() {
        let event = makeEvent(description: referenceDescription, title: "Regular Schedule")
        XCTAssertEqual(parser.parse(from: event).first?.scheduleType, .regular)
    }

    // MARK: Three-column tables (no Total column)

    /// Nov 2 2026, verbatim from the feed (contact line removed): the bell
    /// schedule sits inside "Liturgy with Professional Dress", and its table
    /// has Period / Begin / End and a blank fourth column, which arrives as
    /// nothing. Read four lines at a time, the rows slid out of step and only
    /// Periods 0, 3 and 5 survived. It also posts "Mass 12:15–1:45", which
    /// runs over Periods 5 and 6 — almost certainly lunch.
    func test_threeColumnTable_everyRowParsed_overlapClipped() {
        let desc = "Liturgy with Professional Dress\n\n\n\n\nRegular Schedule (1-7)\n\n\n\n\nFirst Bell @ 7:55AM | 40 minute classes\n\n\n\n\nPeriod\n\n\nBegin\n\n\nEnd\n\n \n\n\n\n0\n\n\n6:45\n\n\n7:45\n\n \n\n\n\n1\n\n\n8:00\n\n\n8:40\n\n \n\n\n\n2\n\n\n8:45\n\n\n9:25\n\n \n\n\n\nBreak\n\n\n9:25\n\n\n9:35\n\n \n\n\n\n3\n\n\n9:40\n\n\n10:20\n\n \n\n\n\n4\n\n\n10:25\n\n\n11:05\n\n \n\n\n\nLiturgy\n\n\n11:10\n\n\n12:15\n\n \n\n\n\nMass\n\n\n12:15\n\n\n1:45\n\n \n\n\n\n5\n\n\n12:50\n\n\n1:30\n\n \n\n\n\n6\n\n\n1:35\n\n\n2:15\n\n \n\n\n7\n2:20\n3:00\n \n\n\n8\n3:05\n3:45\n \n\n\n\n\n"
        let event = makeEvent(description: desc, title: "Liturgy with Professional Dress")
        guard let s = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        func hm(_ c: DateComponents) -> String { String(format: "%d:%02d", c.hour ?? -1, c.minute ?? -1) }
        let rows = s.periods.map { "\($0.name) \(hm($0.startTime))-\(hm($0.endTime))" }
        XCTAssertEqual(rows, [
            "Period 0 6:45-7:45", "Period 1 8:00-8:40", "Period 2 8:45-9:25", "Break 9:25-9:35",
            "Period 3 9:40-10:20", "Period 4 10:25-11:05", "Liturgy 11:10-12:15",
            "Lunch 12:15-12:50",                     // posted as "Mass 12:15-1:45": a second liturgy, no lunch posted
            "Period 5 12:50-13:30", "Period 6 13:35-14:15", "Period 7 14:20-15:00", "Period 8 15:05-15:45",
        ])
        XCTAssertEqual(s.scheduleType, .regularLiturgy)
    }

    /// Only a doubled liturgy on a day with no lunch is renamed. A posted
    /// Lunch, or a single Mass, stays as posted.
    func test_missingLunch_onlyTheDoubledLiturgyCase() {
        func names(_ desc: String) -> [String] {
            parser.parse(from: makeEvent(description: desc, title: "Liturgy Schedule")).first?.periods.map(\.name) ?? []
        }
        let head = "Liturgy Schedule\nPeriod\nBegin\nEnd\n1\n8:00\n8:40\n"
        XCTAssertEqual(names(head + "Mass\n9:00\n10:00\nLunch\n10:00\n10:30\n2\n10:35\n11:15"),
                       ["Period 1", "Mass", "Lunch", "Period 2"], "lunch posted: untouched")
        XCTAssertEqual(names(head + "Mass\n9:00\n10:00\n2\n10:05\n10:45"),
                       ["Period 1", "Mass", "Period 2"], "one Mass: untouched")
        XCTAssertEqual(names(head + "Liturgy\n9:00\n10:00\nMass\n10:00\n10:30\n2\n10:35\n11:15"),
                       ["Period 1", "Liturgy", "Lunch", "Period 2"])
    }

    /// The usual four-column table still parses the same — a minutes total
    /// isn't mistaken for the next row's period number.
    func test_fourColumnTable_totalNotMistakenForPeriod() {
        let desc = "Regular Schedule\nPeriod\nBegin\nEnd\nTotal\n1\n8:00\n8:50\n50\n2\n8:55\n9:45\n50\nBreak\n9:45\n9:55\n10\n3\n10:00\n10:50\n50"
        let event = makeEvent(description: desc, title: "Regular Schedule")
        XCTAssertEqual(parser.parse(from: event).first?.periods.map(\.name), ["Period 1", "Period 2", "Break", "Period 3"])
    }

    // MARK: 4.6 Schedule type inferred as lateStart

    func test_scheduleType_lateStart() {
        let desc = "Late Start Schedule\nPeriod\nBegin\nEnd\nTotal\n1\n9:30\n10:20\n50"
        let event = makeEvent(description: desc, title: "Late Start Schedule")
        XCTAssertEqual(parser.parse(from: event).first?.scheduleType, .lateStart)
    }

    // The ordinary Thursday is titled "Late Start/…/Even Block Schedule" every
    // week. It's an Even Block day, not an unusual one — classing it as a late
    // start sent "Different Schedule Today" every Thursday (Oct 22 2026).
    func test_scheduleType_weeklyThursdayIsEvenBlock() {
        let desc = "Even Block Schedule\n(2,4,6)\nFirst Bell @ 8:55AM\nPeriod\nBegin\nEnd\nTotal\n2\n9:10\n10:40\n90"
        for title in ["Late Start/CLUBS/Even Block Schedule", "Late Start/ADVISING/Even Block Schedule"] {
            let event = makeEvent(description: desc, title: title)
            XCTAssertEqual(parser.parse(from: event).first?.scheduleType, .evenBlock, title)
            XCTAssertEqual(BellScheduleDetector.scheduleType(fromTitle: title), .evenBlock, title)
        }
        XCTAssertEqual(BellScheduleDetector.scheduleType(fromTitle: "Late Start Schedule"), .lateStart)
    }

    // MARK: 4.7 Schedule type inferred as block

    func test_scheduleType_block() {
        // Block days are always odd or even; .block split into the two.
        let desc = "Odd Block Schedule\nPeriod\nBegin\nEnd\nTotal\n1\n8:00\n9:30\n90"
        let event = makeEvent(description: desc, title: "Odd Block Schedule")
        XCTAssertEqual(parser.parse(from: event).first?.scheduleType, .oddBlock)
    }

    // MARK: 4.8 Schedule type inferred as earlyRelease

    func test_scheduleType_earlyRelease() {
        let desc = "Early Release\nPeriod\nBegin\nEnd\nTotal\n1\n8:00\n8:35\n35"
        let event = makeEvent(description: desc, title: "Early Release")
        XCTAssertEqual(parser.parse(from: event).first?.scheduleType, .earlyRelease)
    }

    // MARK: 4.9 PM times without meridiem suffix (hour < 6 → +12)

    func test_pmTimesWithoutSuffix_inferredCorrectly() {
        let desc = "Regular Schedule\nPeriod\nBegin\nEnd\nTotal\n6\n1:15\n2:05\n50"
        let event = makeEvent(description: desc)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let p6 = schedule.periods.first { $0.name == "Period 6" }
        XCTAssertEqual(p6?.startTime.hour, 13)
        XCTAssertEqual(p6?.startTime.minute, 15)
    }

    // MARK: 4.10 Times with AM suffix

    func test_amSuffix_parsedCorrectly() {
        let desc = "Regular Schedule\nPeriod\nBegin\nEnd\nTotal\n0\n7:55AM\n8:45AM\n50"
        let event = makeEvent(description: desc)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let p0 = schedule.periods.first { $0.name == "Period 0" }
        XCTAssertEqual(p0?.startTime.hour, 7)
        XCTAssertEqual(p0?.startTime.minute, 55)
    }

    // MARK: 4.11 Returns nil when no "Period" header found

    func test_noPeriodHeader_returnsNil() {
        let event = makeEvent(description: "Just some random text without the header.")
        XCTAssertNil(parser.parse(from: event).first)
    }

    // MARK: 4.12 Returns nil when description is nil

    func test_nilDescription_returnsNil() {
        let event = makeEvent(description: nil)
        XCTAssertNil(parser.parse(from: event).first)
    }

    // MARK: 4.13 Returns nil when description is empty

    func test_emptyDescription_returnsNil() {
        let event = makeEvent(description: "")
        XCTAssertNil(parser.parse(from: event).first)
    }

    // MARK: 4.14 Period names normalized

    func test_periodNamesNormalized() {
        // "0" → "Period 0", "break" → "Break", "lunch" → "Lunch", "ADVISORY" → "Advisory"
        let desc = """
            Regular Schedule
            Period
            Begin
            End
            Total
            0
            6:45
            7:45
            60
            break
            9:45
            9:55
            10
            lunch
            11:45
            12:15
            30
            ADVISORY
            2:10
            2:40
            30
            """
        let event = makeEvent(description: desc)
        guard let schedule = parser.parse(from: event).first else { return XCTFail("nil schedule") }
        let names = schedule.periods.map(\.name)
        XCTAssertTrue(names.contains("Period 0"))
        XCTAssertTrue(names.contains("Break"))
        XCTAssertTrue(names.contains("Lunch"))
        XCTAssertTrue(names.contains("Advisory"))
    }
}
