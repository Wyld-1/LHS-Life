//
//  ScheduleEngine.swift
//  LaSalle Schedule
//
//  The heart of the live features. Given a BellSchedule, UserSettings,
//  and a current time, answers every "what period is it?" question
//  the app and widgets need.
//
//  Stateless — all methods are pure functions of their inputs.
//  Add this file to: LaSalle Schedule target + LaSalle Schedule Widgets target
//

import Foundation

enum ScheduleEngine {

    // MARK: - Core Types

    /// The complete state of the schedule at a given moment.
    struct ScheduleState {
        let date: Date
        let currentSlot: ActiveSlot?   // nil if school hasn't started or has ended
        let nextSlot: ActiveSlot?      // nil if nothing follows
        let dayState: DayState
    }

    /// A period or break that is either currently active or up next.
    struct ActiveSlot {
        let period: Period
        let config: PeriodConfig?      // nil for breaks/lunch (no config slot)
        let startDate: Date
        let endDate: Date
        /// The moment the state was computed for. Time left and progress are
        /// measured from here rather than from Date(): the same second in
        /// normal use, and correct for any other moment asked about — which
        /// a fake screen-recording clock depends on.
        var referenceDate: Date = Date()

        var timeRemaining: TimeInterval { endDate.timeIntervalSince(referenceDate) }
        var duration: TimeInterval      { endDate.timeIntervalSince(startDate) }
        var progress: Double {          // 0.0 → 1.0
            let elapsed = referenceDate.timeIntervalSince(startDate)
            return max(0, min(1, elapsed / duration))
        }
        var displayName: String { config?.displayName ?? period.name }
    }

    enum DayState {
        case beforeSchool              // Current time is before first period
        case inSession                 // School is actively running
        case betweenPeriods            // Between two periods (passing time / break)
        case afterSchool               // Past last period
        case noSchedule                // No bell schedule for this day
        /// A school day whose posted bell schedule couldn't be read. Never a
        /// guessed schedule instead: the La Salle calendar is the source of
        /// truth, so the app says so and points there. See ScheduleResolver.
        case unreadable
        case pathwaysDay               // Student is off for Pathways
        case holiday                   // School holiday / no school
    }

    // MARK: - Primary Entry Point

    /// Computes the full schedule state for the given moment.
    static func state(
        for date: Date = Date(),
        schedule: BellSchedule?,
        settings: UserSettings,
        isPathwaysDay: Bool = false,
        isHoliday: Bool = false,
        isUnreadable: Bool = false
    ) -> ScheduleState {

        if isHoliday     { return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .holiday) }
        if isPathwaysDay { return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .pathwaysDay) }

        guard let schedule = schedule else {
            return ScheduleState(date: date, currentSlot: nil, nextSlot: nil,
                                 dayState: isUnreadable ? .unreadable : .noSchedule)
        }

        let slots = orderedSlots(from: schedule, settings: settings)
        guard !slots.isEmpty else {
            return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .noSchedule)
        }

        guard let firstSlot = slots.first, let lastSlot = slots.last else {
            return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .noSchedule)
        }

        if date < firstSlot.start {
            let next = makeActiveSlot(from: firstSlot, settings: settings, schedule: schedule, at: date)
            return ScheduleState(date: date, currentSlot: nil, nextSlot: next, dayState: .beforeSchool)
        }

        if date > lastSlot.end {
            return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .afterSchool)
        }

        // Find current slot
        for (i, slot) in slots.enumerated() {
            if date >= slot.start && date <= slot.end {
                let current = makeActiveSlot(from: slot, settings: settings, schedule: schedule, at: date)
                let next = i + 1 < slots.count
                    ? makeActiveSlot(from: slots[i + 1], settings: settings, schedule: schedule, at: date)
                    : nil
                return ScheduleState(date: date, currentSlot: current, nextSlot: next, dayState: .inSession)
            }
        }

        // Between periods
        for i in 0..<(slots.count - 1) {
            let thisEnd  = slots[i].end
            let nextStart = slots[i + 1].start
            if date > thisEnd && date < nextStart {
                let next = makeActiveSlot(from: slots[i + 1], settings: settings, schedule: schedule, at: date)
                return ScheduleState(date: date, currentSlot: nil, nextSlot: next, dayState: .betweenPeriods)
            }
        }

        return ScheduleState(date: date, currentSlot: nil, nextSlot: nil, dayState: .inSession)
    }

    // MARK: - Header String Helpers

    /// "42 min left in Chemistry"  /  "English in 8 min"  etc.
    static func headerPrimaryText(for state: ScheduleState) -> String {
        switch state.dayState {
        case .inSession:
            guard let slot = state.currentSlot else { return "" }
            let mins = Int(ceil(slot.timeRemaining / 60))
            return "\(mins) min left in \(slot.displayName)"
        case .betweenPeriods:
            guard let next = state.nextSlot else { return "" }
            let mins = Int(ceil(next.startDate.timeIntervalSince(state.date) / 60))
            return "\(next.displayName) in \(mins) min"
        case .beforeSchool:
            guard let next = state.nextSlot else { return "No school today" }
            let mins = Int(ceil(next.startDate.timeIntervalSince(state.date) / 60))
            return mins > 60
                ? "School starts at \(timeString(next.startDate))"
                : "School starts in \(mins) min"
        case .afterSchool:  return "School's out"
        case .noSchedule:   return "No schedule today"
        case .unreadable:   return "Today's bell schedule couldn't be read. Check the La Salle calendar"
        case .pathwaysDay:  return "Pathways Day — off campus"
        case .holiday:      return "No school today"
        }
    }

    static func headerSecondaryText(for state: ScheduleState) -> String? {
        switch state.dayState {
        case .inSession:
            guard let next = state.nextSlot else { return nil }
            return "Next: \(next.displayName) at \(timeString(next.startDate))"
        case .betweenPeriods:
            guard let next = state.nextSlot else { return nil }
            return "Until \(timeString(next.endDate))"
        default:
            return nil
        }
    }

    // MARK: - Backward Lookup

    /// The slot immediately preceding `date` — the last one to have ended,
    /// whatever it is.
    ///
    /// Exists for surfaces that need "what did you just come from?" rather
    /// than "what period is it?" — during passing time the useful answer is
    /// the slot behind you, not the one ahead.
    ///
    /// Does NOT skip Lunch or Break. If lunch just ended, lunch is the honest
    /// answer and callers that only care about classes will get nil out of
    /// their own period-number parse. Skipping them would silently reach past
    /// a real gap in the day and name a class the student left an hour ago.
    ///
    /// Deliberately does NOT know about dayState. After school this returns
    /// the last slot of the day, which is correct as a raw query — callers
    /// that only want it during passing time gate on dayState themselves.
    static func previousSlot(
        for date: Date = Date(),
        schedule: BellSchedule?,
        settings: UserSettings
    ) -> ActiveSlot? {
        guard let schedule else { return nil }
        guard let slot = orderedSlots(from: schedule, settings: settings)
            .last(where: { $0.end <= date })
        else { return nil }
        return makeActiveSlot(from: slot, settings: settings, schedule: schedule, at: date)
    }

    /// When this student's day starts and ends — the first and last slot they
    /// actually have, so Period 0 only counts if it's turned on. Nil if
    /// nothing on the schedule applies to them.
    static func dayBounds(
        schedule: BellSchedule,
        settings: UserSettings
    ) -> (start: Date, end: Date)? {
        let slots = orderedSlots(from: schedule, settings: settings)
        guard let first = slots.first, let last = slots.last else { return nil }
        return (first.start, last.end)
    }

    // MARK: - Private Helpers

    /// Visible periods resolved to concrete start/end Dates and sorted.
    /// Shared by `state` and `previousSlot` so the two can never
    /// disagree about which periods exist or what order they run in.
    private static func orderedSlots(
        from schedule: BellSchedule,
        settings: UserSettings
    ) -> [(period: Period, start: Date, end: Date)] {
        visiblePeriods(from: schedule, settings: settings)
            .compactMap { period -> (period: Period, start: Date, end: Date)? in
                guard let s = period.startDate(on: schedule.date),
                      let e = period.endDate(on: schedule.date) else { return nil }
                return (period, s, e)
            }
            .sorted { $0.start < $1.start }
    }

    private static func visiblePeriods(from schedule: BellSchedule, settings: UserSettings) -> [Period] {
        schedule.periods.filter { period in
            // Special rows (Break, Lunch) are always shown
            guard let periodNum = periodNumber(from: period.name) else { return true }
            return settings.config(for: periodNum)?.isEnabled ?? true
        }
    }

    /// "Period 3" → 3.  "Break" / "Lunch" / anything else → nil.
    ///
    /// SINGLE SOURCE OF TRUTH for this parse. It previously existed in four
    /// places — here, DayColumn, PeriodBlock, and HomeworkPopup — each with
    /// its own copy. They agreed, but a divergence would have been nasty and
    /// silent: the homework popup could pre-select a different class than the
    /// grid was showing, with nothing visibly broken.
    ///
    /// Deliberately strict: exactly two space-separated components, the first
    /// case-insensitively "period", the second a plain Int. "Period 3A" and
    /// "Zero Period" both return nil rather than guessing.
    /// The next school day after `date` on which `period` meets — midnight of
    /// that day. "Next class" in the homework popup.
    ///
    /// Goes by each day's posted bell schedule rather than a weekly rule, so
    /// it follows whatever the school does: an Odd Block day lists periods
    /// 1, 3, 5, 7 and an Even Block day 2, 4, 6, a Friday rolls over the
    /// weekend, and a Monday holiday rolls on to Tuesday. `isSchoolDay` rules
    /// out holidays and the student's own Pathways days. Three weeks ahead at
    /// most; nil if the class doesn't meet in that time (a break, Jan Term).
    ///
    /// A school day whose schedule couldn't be read (`isUnreadable`) counts
    /// as a meeting: the class may well meet, and homework due a day early
    /// beats homework due a day late.
    static func nextMeeting(
        of period: Int,
        after date: Date,
        isSchoolDay: (Date) -> Bool,
        schedule: (String) -> BellSchedule?,
        isUnreadable: (String) -> Bool = { _ in false },
        calendar: Calendar = .current
    ) -> Date? {
        let today = calendar.startOfDay(for: date)
        for offset in 1...21 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  isSchoolDay(day) else { continue }
            let key = DateFormatter.isoDay.string(from: day)
            if isUnreadable(key) { return day }
            guard let bells = schedule(key) else { continue }
            // "Period 5 Final" on a finals day is still Period 5 meeting.
            let meets = bells.periods.contains { p in
                let name = p.name.hasSuffix(" Final") ? String(p.name.dropLast(" Final".count)) : p.name
                return periodNumber(from: name) == period
            }
            if meets { return day }
        }
        return nil
    }

    static func periodNumber(from name: String) -> Int? {
        let parts = name.split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "period" else { return nil }
        return Int(parts[1])
    }

    private static func makeActiveSlot(
        from slot: (period: Period, start: Date, end: Date),
        settings: UserSettings,
        schedule: BellSchedule,
        at date: Date
    ) -> ActiveSlot {
        let periodNum = periodNumber(from: slot.period.name)
        let config    = periodNum.flatMap { settings.config(for: $0) }
        return ActiveSlot(period: slot.period, config: config, startDate: slot.start, endDate: slot.end,
                          referenceDate: date)
    }

    static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        f.amSymbol = "AM"
        f.pmSymbol = "PM"
        return f.string(from: date)
    }

    /// "9:30": the Dynamic Island's form. A bell is never in doubt about
    /// AM or PM, and this fits next to a bell icon.
    static func shortTimeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm"
        return f.string(from: date)
    }

    // MARK: - Next bell

    /// The bell the iPad rail shows.
    enum NextBell: Equatable {
        case today(Date)
        /// Today has no more bells and school meets tomorrow: the first one.
        case tomorrow(Date)
        /// Nothing to promise: a weekend, a break, or a schedule that
        /// couldn't be read. Friday afternoon and Saturday land here, because
        /// "Monday's bell" two days out is a fact nobody needs in a corner of
        /// the screen, and it could be read as today's.
        case none
    }

    /// `tomorrow` is the state at the very start of the next day, when the
    /// first class is still ahead.
    static func nextBell(today: ScheduleState, tomorrow: ScheduleState) -> NextBell {
        switch today.dayState {
        case .inSession:
            return today.currentSlot.map { .today($0.endDate) } ?? .none
        case .beforeSchool, .betweenPeriods:
            return today.nextSlot.map { .today($0.startDate) } ?? .none
        case .unreadable:
            // Read, never guess: bells may still be ringing today, so
            // tomorrow's time here would look like today's next one.
            return .none
        case .afterSchool, .noSchedule, .holiday, .pathwaysDay:
            guard tomorrow.dayState == .beforeSchool, let first = tomorrow.nextSlot else { return .none }
            return .tomorrow(first.startDate)
        }
    }
}
