//
//  ScheduleResolver.swift
//  LHS Life
//
//  Turns the calendar's events into each day's bell schedule — or, when a
//  day's posting can't be read, into a ScheduleProblem saying so.
//
//  THE RULE: read, never guess. The La Salle calendar is the source of truth.
//  A school day whose posting can't be read (no times, a picture that won't
//  read, or a parse that fails ScheduleValidator) gets no schedule at all.
//  The app shows that it couldn't read the day and links to the school's
//  calendar; the day is reported, so it shows up on the server's dashboard
//  and can be fixed at the source; and nothing that depends on bell times —
//  the Live Activity, late-start and school-starts reminders, Siri's answers —
//  acts on it.
//
//  This replaced a set of "floor rules" that filled such days with a standard
//  Regular, Odd or Even Block schedule, last year's Mass of the Holy Spirit
//  times, or Regular for everyone not serving on a Serve-a-thon day. Those
//  guesses were wrong on exactly the days that matter — the special ones —
//  and nothing could tell a guess from the real thing.
//
//  Built-in schedules that aren't guesses stay: the serving grade's Serve-a-
//  thon block (ServeAThonService) and the per-grade Senior Presentation and
//  finals handling in the parsers.
//
//  A day fixed on the dashboard (DayOverrideStore) beats all of it: someone
//  looked at the day and said what its bells are, or that it has none.
//
//  Pure — no network, no settings object — so a whole year of the real feed
//  can be run through it in a test.
//

import Foundation

/// A school day whose posted bell schedule couldn't be read.
struct ScheduleProblem: Codable, Hashable {
    let dayKey: String
    /// The calendar event the schedule was posted in.
    let title: String
    /// Why, in a phrase: "posted periods 1–7, found 0, 3, 5".
    let reason: String

    /// What goes to the server's dashboard. Problem details are cut at 160
    /// characters there, so the reason goes first.
    var reportDetail: String { "\(reason) — \(title)" }
}

struct ResolvedSchedules {
    /// Days with a schedule the app can trust.
    var schedules: [String: BellSchedule] = [:]
    /// Days with something posted that couldn't be read.
    var unreadable: [String: ScheduleProblem] = [:]
}

enum ScheduleResolver {

    static func resolve(
        events: [SchoolEvent],
        graduationYear: Int,
        referenceDate: Date = Date(),
        parser: BellScheduleParser = BellScheduleParser(),
        cachedImagePeriods: (SchoolEvent) -> [Period]? = { _ in nil },
        overrides: [String: DayOverride] = [:]
    ) -> ResolvedSchedules {
        var out = ResolvedSchedules()
        let holidays = Set(events.filter(\.isHoliday).map(\.dayKey))

        func note(_ problem: ScheduleProblem) {
            // The first reason found for a day is the one reported.
            if out.unreadable[problem.dayKey] == nil { out.unreadable[problem.dayKey] = problem }
        }

        // Every posting that carries a bell schedule.
        for event in events where event.hasBellSchedule && !event.isHoliday {
            let reading = parser.read(from: event, graduationYear: graduationYear)
            // A table the parser could tell it read wrong (a finals table
            // missing periods): every day it posts, with the reason.
            if !reading.unreadable.isEmpty {
                for (day, reason) in reading.unreadable.sorted(by: { $0.key < $1.key }) {
                    note(ScheduleProblem(dayKey: day, title: event.title, reason: reason))
                }
                continue
            }
            var parsed = reading.schedules
            if parsed.isEmpty, let periods = cachedImagePeriods(event), !periods.isEmpty {
                parsed = [imageSchedule(for: event, periods: periods)]
            }
            // An event that only mentions a schedule or a class period ("…within
            // their class periods") isn't a posting, and failing to read it
            // says nothing about the day.
            let isPosting = isSchedulePosting(event)
            guard !parsed.isEmpty else {
                guard isPosting else { continue }
                let isPicture = ScheduleImageParser.imageURL(inHTML: event.htmlDescription) != nil
                note(ScheduleProblem(
                    dayKey: event.dayKey, title: event.title,
                    reason: isPicture ? "posted as a picture the app couldn't read" : "no bell times in the posting"
                ))
                continue
            }
            for schedule in parsed {
                if let reason = ScheduleValidator.problem(with: schedule, postedText: event.description) {
                    if isPosting { note(ScheduleProblem(dayKey: schedule.dayKey, title: event.title, reason: reason)) }
                    continue
                }
                // Finals and Senior Presentation are never replaced by a
                // lower-priority posting: a Professional Dress event embeds a
                // Regular table and would otherwise clobber them.
                if let existing = out.schedules[schedule.dayKey],
                   isProtected(existing), !isProtected(schedule) { continue }
                out.schedules[schedule.dayKey] = schedule
            }
        }

        // A Professional Dress day is a school day, so one with no schedule
        // from any posting is a schedule that wasn't posted — not a day off.
        for event in events where event.isProfessionalDress {
            let day = event.dayKey
            guard out.schedules[day] == nil, !holidays.contains(day) else { continue }
            note(ScheduleProblem(dayKey: day, title: event.title,
                                 reason: "a school day with no bell schedule posted"))
        }

        // Serve-a-thon: the serving grade's day is the service itself, one
        // block, built in. Everyone else is in class — on a schedule the
        // calendar has to post.
        let myServeDays = ServeAThonService.serveDayKeys(
            events: events, graduationYear: graduationYear, referenceDate: referenceDate
        )
        for day in myServeDays {
            guard let date = events.first(where: { $0.dayKey == day })?.startDate
                    ?? DateFormatter.isoDay.date(from: day) else { continue }
            out.schedules[day] = ServeAThonService.schedule(on: date, dayKey: day)
        }
        for day in ServeAThonService.allSeriesDayKeys(in: events)
        where out.schedules[day] == nil && !myServeDays.contains(day) && !holidays.contains(day) {
            note(ScheduleProblem(dayKey: day, title: "Serve-a-thon",
                                 reason: "no bell schedule posted for the grades in class"))
        }

        // One readable posting is enough: a day isn't unreadable because a
        // second event on it failed.
        for day in out.schedules.keys { out.unreadable[day] = nil }

        // Day fixes from the dashboard come last and win: a person looked at
        // the day and said what it is. See DayOverrideStore.
        for (day, fix) in overrides {
            switch fix.bellsKind {
            case .fixed:
                // A fix that fails the app's checks is ignored, not half-used.
                guard let schedule = fix.schedule(on: day) else { continue }
                out.schedules[day] = schedule
                out.unreadable[day] = nil
            case .none:
                out.schedules[day] = nil
                out.unreadable[day] = nil
            case .posted:
                break
            }
        }
        return out
    }

    /// A schedule read from the picture a day's times were posted as.
    static func imageSchedule(for event: SchoolEvent, periods: [Period]) -> BellSchedule {
        BellSchedule(
            id: "\(event.id)-image",
            date: event.startDate,
            scheduleType: BellScheduleDetector.scheduleType(fromTitle: event.title),
            periods: periods,
            sourceEventID: event.id
        )
    }

    /// A posting of a day's bells: a Schedules-category event, a schedule
    /// title (Senior Presentation, finals), or a description with bell times
    /// in it. SchoolEvent.hasBellSchedule is broader on purpose — it decides
    /// what's worth TRYING to parse, and matches any mention of "schedule" or
    /// "period" — but only a real posting makes a day unreadable.
    static func isSchedulePosting(_ event: SchoolEvent) -> Bool {
        if event.category == .schedules { return true }
        if BellScheduleDetector.looksLikeBellScheduleTitle(event.title) { return true }
        let text = event.description ?? ""
        let times = (try? NSRegularExpression(pattern: #"\b\d{1,2}:\d{2}\b"#))?
            .numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) ?? 0
        return times >= 4
    }

    private static func isProtected(_ s: BellSchedule) -> Bool {
        s.scheduleType == .finals || s.scheduleType == .seniorPresentation
    }
}
