//
//  ScheduleTrustTests.swift
//  LHS LifeTests
//
//  Read, never guess: ScheduleValidator decides whether a parsed schedule can
//  be trusted, and ScheduleResolver turns the calendar into trusted schedules
//  and unreadable days — never a stand-in. The last test runs a whole school
//  year of the real feed (Fixtures/calendar-2026-11-04.ics, contacts removed)
//  through it.
//

import XCTest
@testable import LHS_Life

@MainActor
final class ScheduleTrustTests: XCTestCase {

    // MARK: - Helpers

    private let day = makeDate(year: 2026, month: 11, day: 2, hour: 0, minute: 0)

    private func schedule(_ rows: [(String, Int, Int, Int, Int)], type: ScheduleType = .regular) -> BellSchedule {
        makeSchedule(on: day, periods: rows.map { makePeriod(name: $0.0, startH: $0.1, startM: $0.2, endH: $0.3, endM: $0.4) }, type: type)
    }

    private func event(_ title: String, description: String?, category: EventCategory = .schedules,
                       on date: Date? = nil) -> SchoolEvent {
        SchoolEvent(id: UUID().uuidString, title: title, startDate: date ?? day, endDate: date ?? day,
                    isAllDay: true, location: nil, description: description, htmlDescription: nil,
                    url: nil, category: category)
    }

    // MARK: - ScheduleValidator

    func test_validator_declaredPeriodsMustAllBeThere() {
        // What the Nov 2 2026 table parsed to before the parser was fixed.
        let partial = schedule([("Period 0", 6, 45, 7, 45), ("Period 3", 9, 40, 10, 20), ("Period 5", 12, 50, 13, 30)],
                               type: .regularLiturgy)
        XCTAssertEqual(ScheduleValidator.problem(with: partial, postedText: "Regular Schedule (1-7)\nPeriod\nBegin"),
                       "posted periods 1–7, found 0, 3, 5")
        let odd = schedule([("Period 1", 8, 0, 9, 30), ("Period 3", 9, 45, 11, 15), ("Period 5", 11, 50, 13, 20)], type: .oddBlock)
        XCTAssertEqual(ScheduleValidator.problem(with: odd, postedText: "Odd Block Schedule (1\\,3\\,5\\,7)"),
                       "posted periods 1, 3, 5, 7, found 1, 3, 5")
    }

    func test_validator_extrasAreFine_andTypesStandInWithoutADeclaration() {
        let full = schedule((0...8).map { ("Period \($0)", 7 + $0, 0, 7 + $0, 45) })
        XCTAssertNil(ScheduleValidator.problem(with: full, postedText: "Regular Schedule (1-7)"), "Period 0 and a stray 8 are fine")
        let even = schedule([("Period 2", 9, 10, 10, 40), ("Period 4", 11, 50, 13, 20)], type: .evenBlock)
        XCTAssertEqual(ScheduleValidator.problem(with: even, postedText: nil), "posted periods 2, 4, 6, found 2, 4")
        // No fixed set for these: a short day is meant to be short.
        let finals = schedule([("Period 5 Final", 8, 5, 9, 30), ("Period 6 Final", 9, 45, 11, 10)], type: .finals)
        XCTAssertNil(ScheduleValidator.problem(with: finals, postedText: nil))
    }

    func test_validator_sanity() {
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([]), postedText: nil), "no bell times found")
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 1", 9, 0, 8, 0)], type: .custom), postedText: nil),
                       "Period 1 ends before it starts")
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 1", 8, 0, 8, 40), ("Period 1", 9, 0, 9, 40)], type: .custom),
                                                 postedText: nil), "Period 1 is listed twice")
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 1", 2, 0, 3, 0)], type: .custom), postedText: nil),
                       "Period 1 is outside the school day")
    }

    /// What a misread picture or a time on the wrong row looks like.
    func test_validator_rowsInOrderAndUsualLengths() {
        // 8:35 read for 8:55: Period 2 starts inside Period 1.
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 1", 8, 0, 8, 50), ("Period 2", 8, 35, 9, 45)], type: .custom),
                                                 postedText: nil), "Period 2 starts before Period 1 ends")
        // A row out of order is the same thing.
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 2", 9, 0, 9, 45), ("Period 1", 8, 0, 8, 50)], type: .custom),
                                                 postedText: nil), "Period 1 starts before Period 2 ends")
        // 9:05–1:35 read for 9:05–10:35.
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Period 1", 9, 5, 13, 35)], type: .finals), postedText: nil),
                       "Period 1 runs 270 minutes")
        XCTAssertEqual(ScheduleValidator.problem(with: schedule([("Lunch", 11, 45, 13, 45)], type: .custom), postedText: nil),
                       "Lunch runs 120 minutes")
        // Back to back is fine, and so is a long liturgy or presentation.
        XCTAssertNil(ScheduleValidator.problem(with: schedule([("Period 1", 8, 0, 9, 30), ("Break", 9, 30, 9, 40),
                                                               ("Liturgy", 9, 40, 13, 40)], type: .custom), postedText: nil))
    }

    func test_validator_declarationParsing() {
        XCTAssertEqual(ScheduleValidator.declaredPeriods(in: "Regular Schedule (1-7)"), Set(1...7))
        XCTAssertEqual(ScheduleValidator.declaredPeriods(in: "Even Block Schedule  (2\\,4\\,6)"), [2, 4, 6])
        XCTAssertNil(ScheduleValidator.declaredPeriods(in: "Special Early Release (11:40 AM) Schedule"))
        XCTAssertNil(ScheduleValidator.declaredPeriods(in: "Class of (2027)"))
        XCTAssertNil(ScheduleValidator.declaredPeriods(in: nil))
    }

    // MARK: - ScheduleResolver

    func test_resolver_neverGuesses() {
        let proDress = event("Professional Dress Day", description: nil, category: .studentActivities)
        let bareOdd = event("Odd Block Schedule", description: nil,
                            on: makeDate(year: 2026, month: 11, day: 4, hour: 0, minute: 0))
        let resolved = ScheduleResolver.resolve(events: [proDress, bareOdd], graduationYear: 2028, referenceDate: day)
        XCTAssertTrue(resolved.schedules.isEmpty, "no stand-in Regular or Odd Block times")
        XCTAssertEqual(resolved.unreadable["2026-11-02"]?.reason, "a school day with no bell schedule posted")
        XCTAssertEqual(resolved.unreadable["2026-11-04"]?.reason, "no bell times in the posting")
    }

    func test_resolver_holidaysAndMentionsArentUnreadable() {
        let holiday = event("No School - Thanksgiving Holiday", description: nil)
        let mention = event("Jan Term: Course Requests Due",
                            description: "Students will complete their requests within their class periods",
                            category: .academics)
        let resolved = ScheduleResolver.resolve(events: [holiday, mention], graduationYear: 2028, referenceDate: day)
        XCTAssertTrue(resolved.unreadable.isEmpty)
    }

    func test_resolver_oneReadablePostingIsEnough() {
        let broken = event("Liturgy Schedule", description: "Regular Schedule (1-7)\nPeriod\nBegin\nEnd\n3\n9:40\n10:20\n5\n12:50\n1:30")
        let good = event("Regular Schedule", description: "Regular Schedule (1-7)\nPeriod\nBegin\nEnd\nTotal\n" +
                         (1...7).map { "\($0)\n\(7 + $0):00\n\(7 + $0):45\n45" }.joined(separator: "\n"))
        var resolved = ScheduleResolver.resolve(events: [broken], graduationYear: 2028, referenceDate: day)
        XCTAssertEqual(resolved.unreadable["2026-11-02"]?.reason, "posted periods 1–7, found 3, 5")
        XCTAssertNil(resolved.schedules["2026-11-02"])
        resolved = ScheduleResolver.resolve(events: [broken, good], graduationYear: 2028, referenceDate: day)
        XCTAssertNil(resolved.unreadable["2026-11-02"])
        XCTAssertEqual(resolved.schedules["2026-11-02"]?.periods.count, 7)
    }

    // MARK: - ScheduleEngine

    func test_engine_unreadableDayState() {
        let settings = makeDefaultSettings()
        XCTAssertEqual(ScheduleEngine.state(for: day, schedule: nil, settings: settings, isUnreadable: true).dayState, .unreadable)
        XCTAssertEqual(ScheduleEngine.state(for: day, schedule: nil, settings: settings, isHoliday: true, isUnreadable: true).dayState,
                       .holiday, "a holiday is a holiday")
        XCTAssertEqual(ScheduleEngine.state(for: day, schedule: nil, settings: settings).dayState, .noSchedule)
    }

    func test_nextMeeting_stopsAtAnUnreadableDay() {
        let friday = makeDate(year: 2026, month: 10, day: 30, hour: 9, minute: 0)
        let found = ScheduleEngine.nextMeeting(of: 4, after: friday, isSchoolDay: { _ in true },
                                               schedule: { _ in nil }, isUnreadable: { $0 == "2026-11-02" })
        XCTAssertEqual(found.map { DateFormatter.isoDay.string(from: $0) }, "2026-11-02",
                       "the class may well meet — due a day early beats a day late")
    }

    // MARK: - Next bell (the iPad rail)

    private func slot(_ start: Date, _ end: Date) -> ScheduleEngine.ActiveSlot {
        ScheduleEngine.ActiveSlot(period: makePeriod(name: "Period 3", startH: 9, startM: 0, endH: 9, endM: 50),
                                  config: nil, startDate: start, endDate: end)
    }

    private func state(_ dayState: ScheduleEngine.DayState, current: ScheduleEngine.ActiveSlot? = nil,
                       next: ScheduleEngine.ActiveSlot? = nil) -> ScheduleEngine.ScheduleState {
        ScheduleEngine.ScheduleState(date: day, currentSlot: current, nextSlot: next, dayState: dayState)
    }

    func test_nextBell_duringTheDay() {
        let nine = makeDate(year: 2026, month: 11, day: 2, hour: 9, minute: 0)
        let ten = makeDate(year: 2026, month: 11, day: 2, hour: 10, minute: 0)
        let tomorrow = state(.beforeSchool, next: slot(ten, ten))
        XCTAssertEqual(ScheduleEngine.nextBell(today: state(.inSession, current: slot(nine, ten)), tomorrow: tomorrow),
                       .today(ten), "class ends at the next bell")
        XCTAssertEqual(ScheduleEngine.nextBell(today: state(.betweenPeriods, next: slot(ten, ten)), tomorrow: tomorrow),
                       .today(ten), "passing: the next class starts at it")
        XCTAssertEqual(ScheduleEngine.nextBell(today: state(.beforeSchool, next: slot(ten, ten)), tomorrow: tomorrow),
                       .today(ten))
    }

    func test_nextBell_afterTheLastBellLooksOneDayAhead() {
        let first = makeDate(year: 2026, month: 11, day: 3, hour: 8, minute: 0)
        let schoolTomorrow = state(.beforeSchool, next: slot(first, first))
        for today in [ScheduleEngine.DayState.afterSchool, .noSchedule, .holiday, .pathwaysDay] {
            XCTAssertEqual(ScheduleEngine.nextBell(today: state(today), tomorrow: schoolTomorrow), .tomorrow(first))
        }
    }

    func test_nextBell_promisesNothingTwoDaysOut() {
        let first = makeDate(year: 2026, month: 11, day: 3, hour: 8, minute: 0)
        // Friday afternoon, Saturday, and the last day before a break.
        for tomorrow in [ScheduleEngine.DayState.noSchedule, .holiday, .pathwaysDay, .unreadable] {
            XCTAssertEqual(ScheduleEngine.nextBell(today: state(.afterSchool), tomorrow: state(tomorrow)), .none)
        }
        // Bells may be ringing on an unreadable day: tomorrow's would look like today's.
        XCTAssertEqual(ScheduleEngine.nextBell(today: state(.unreadable),
                                               tomorrow: state(.beforeSchool, next: slot(first, first))), .none)
    }

    // MARK: - A whole year of the real feed

    /// Every day in the feed as of Nov 4 2026. 44 days read cleanly; 15 are
    /// postings with no bell times yet — finals, Jan Term, the first day of
    /// second semester, a March early release — and come out unreadable, not
    /// guessed. Before ScheduleResolver, finals and Jan Term showed "No school
    /// today". A new snapshot of the feed can be dropped in to see what would
    /// break; then this list is the thing to update.
    func test_wholeYear_realFeed() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "calendar-2026-11-04", withExtension: "ics"))
        let events = try ICalParser.parse(String(contentsOf: url, encoding: .utf8))
        let resolved = ScheduleResolver.resolve(events: events, graduationYear: 2028,
                                                referenceDate: makeDate(year: 2026, month: 11, day: 4, hour: 12, minute: 0))

        XCTAssertEqual(resolved.unreadable.keys.sorted(), [
            "2026-12-16", "2026-12-17", "2026-12-18",
            "2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07", "2027-01-08",
            "2027-01-11", "2027-01-12", "2027-01-13", "2027-01-14", "2027-01-15",
            "2027-01-19", "2027-03-26",
        ])
        XCTAssertTrue(resolved.unreadable.values.allSatisfy { $0.reason == "no bell times in the posting" })
        XCTAssertEqual(resolved.schedules.count, 44)
        XCTAssertTrue(Set(resolved.schedules.keys).isDisjoint(with: resolved.unreadable.keys))

        // The day that started this: Nov 2's liturgy table, every period, lunch named.
        let nov2 = try XCTUnwrap(resolved.schedules["2026-11-02"])
        XCTAssertEqual(nov2.scheduleType, .regularLiturgy)
        XCTAssertEqual(nov2.periods.map(\.name),
                       ["Period 0", "Period 1", "Period 2", "Break", "Period 3", "Period 4",
                        "Liturgy", "Lunch", "Period 5", "Period 6", "Period 7", "Period 8"])
        // Thursdays stay Even Block, Wednesdays Odd.
        XCTAssertEqual(resolved.schedules["2026-11-05"]?.scheduleType, .evenBlock)
        XCTAssertEqual(resolved.schedules["2026-11-04"]?.scheduleType, .oddBlock)
    }
}


// MARK: - Privacy policy

final class PrivacyPolicyTests: XCTestCase {
    /// The policy is Markdown so its hosted copy reads the same; this keeps
    /// its contact address and AppConstants.contactEmail from drifting apart.
    func test_policyNamesTheContactEmail() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PRIVACY", withExtension: "md"))
        let policy = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(policy.contains("mailto:\(AppConstants.contactEmail)"))
        XCTAssertFalse(policy.contains("[contact email]"))
    }
}

// MARK: - Settings initials

final class InitialsAvatarTests: XCTestCase {
    func test_initialsFromSchoolEmail() {
        XCTAssertEqual(InitialsAvatar.initials(fromEmail: "llefohn28@example.org"), "LL")
        XCTAssertEqual(InitialsAvatar.initials(fromEmail: "JDoe27@example.org"), "JD")
        XCTAssertNil(InitialsAvatar.initials(fromEmail: ""), "signed out: a person instead")
        XCTAssertNil(InitialsAvatar.initials(fromEmail: "x9@example.org"), "fewer than two letters")
    }
}
