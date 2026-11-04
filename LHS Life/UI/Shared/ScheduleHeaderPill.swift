//
//  ScheduleHeaderPill.swift
//  LHS Life
//
//  The schedule status pill — "3 min left · 9:45 AM" over "Next: Period 3",
//  "No school today", etc. Shared by iPhone (nav bar principal item) and iPad (sidebar Today
//  module). Platform-agnostic: no device-specific layout here.
//
//  EASTER EGG — hold the pill for 5 seconds while it shows "No school today"
//  (holiday or noSchedule state). At 5s a haptic fires, EasterEggState.shared
//  is loaded, and EasterEggOverlay (mounted in AppTabContainer) takes over.
//  The pill itself shows nothing special — the overlay covers the whole screen.
//

import SwiftUI

// MARK: - Glass modifier

private struct CapsuleGlassModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
        }
    }
}

// MARK: - Schedule Header Pill

struct ScheduleHeaderPill: View {

    @Environment(CalendarStore.self) private var store
    @Environment(UserSettings.self) private var settings

    var onPillTap: (() -> Void)? = nil
    var onEventTap: ((SchoolEvent) -> Void)? = nil

    /// When true, suppresses the pill's own background/glass surface — use when
    /// the system already provides one (nav bar toolbar item,
    /// tabViewBottomAccessory). Covers BOTH the iOS 26 glassEffect and the
    /// pre-26 frosted Capsule + shadow; either one double-applies material when
    /// the pill sits inside a surface the system already drew.
    var suppressGlass: Bool = false

    @State private var now: Date = Date()
    @State private var timer: Timer? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    // MARK: Easter egg — trigger only
    //
    // The pill owns the 5s long-press detection and nothing else.
    // EasterEggState.shared bridges to EasterEggOverlay.
    private var egg: EasterEggState { EasterEggState.shared }
    @State private var longPressTimer: Timer? = nil
    private let easterEggDuration: TimeInterval = 5.0

    // MARK: AP exam state

    private var apExamState: APExamService.APExamState {
        let dayKey = DateFormatter.isoDay.string(from: now)
        return APExamService.examState(
            for: dayKey, events: store.events(on: dayKey), settings: settings
        )
    }

    private var inAPMode: Bool {
        guard settings.apModeEnabledToday else { return false }
        if case .mine(_, let start, let end, _) = apExamState {
            return now >= start && now < end
        }
        return false
    }

    private var apModeExamDone: Bool {
        guard settings.apModeEnabledToday else { return false }
        if case .mine(_, _, let end, _) = apExamState { return now >= end }
        return false
    }

    private var state: ScheduleEngine.ScheduleState { store.todayState(at: now) }

    // MARK: - Body

    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 2) {
                Text(DebugClock.shared.forcedPrimaryText ?? primaryText)
                    .font(.lsHeadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let sub = DebugClock.shared.forcedPrimaryText != nil
                    ? DebugClock.shared.forcedSecondaryText
                    : secondaryText {
                    Text(sub)
                        .font(.lsCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            Spacer()
        }
        .padding(.horizontal, LS.md)
        .frame(height: 44)
        .overlay(alignment: .leading) {
            if let forced = DebugClock.shared.forcedProgress {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.lsBlue)
                        .opacity(0.18)
                        .frame(width: geo.size.width * forced)
                }
            } else if !settings.apModeEnabledToday {
                if state.dayState == .inSession, let slot = state.currentSlot {
                    GeometryReader { geo in
                        Capsule()
                            .fill(progressColor(slot: slot))
                            .opacity(0.18)
                            .frame(width: geo.size.width * slot.progress)
                            .animation(.lsFade, value: slot.progress)
                    }
                } else if state.dayState == .betweenPeriods, let next = state.nextSlot {
                    GeometryReader { geo in
                        Capsule()
                            .fill(Color.lsTertiary)
                            .opacity(0.18)
                            .frame(width: geo.size.width * passingProgress(nextStart: next.startDate))
                    }
                }
            }
        }
        .clipShape(Capsule())
        .background {
            if #available(iOS 26, *) { Color.clear } else if suppressGlass { Color.clear } else {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay { Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            }
        }
        .contentShape(Capsule())
        .onTapGesture {
            // The schedule couldn't be read: the school's calendar has it.
            if state.dayState == .unreadable && !inAPMode {
                openURL(AppConstants.schoolCalendarURL)
            } else if let event = tappableEvent, let onEventTap {
                onEventTap(event)
            } else {
                onPillTap?()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // Only arm during no-school states and when overlay isn't
                    // already showing (prevents re-triggering while dismissing)
                    if isNoSchoolState && !egg.isVisible && longPressTimer == nil {
                        startLongPressTimer()
                    }
                }
                .onEnded { _ in
                    cancelLongPressTimer()
                }
        )
        .ifTrue(!suppressGlass) { $0.modifier(CapsuleGlassModifier()) }
        .onAppear  { now = DebugClock.shared.now; startTimer() }
        // Back from the background: catch up now rather than at the next
        // minute tick, which could leave a stale "3 min left" for up to 59 s.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = DebugClock.shared.now }
        }
        .onDisappear { stopTimer() }
    }

    // MARK: - Easter egg helpers

    private var isNoSchoolState: Bool {
        switch state.dayState {
        case .holiday, .noSchedule: return true
        default: return false
        }
    }

    private func startLongPressTimer() {
        var elapsed = 0.0
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
            elapsed += 0.05
            if elapsed >= self.easterEggDuration {
                t.invalidate()
                self.longPressTimer = nil
                HapticEngine.shared.bump()
                self.triggerEasterEgg()
            }
        }
    }

    private func cancelLongPressTimer() {
        longPressTimer?.invalidate()
        longPressTimer = nil
    }

    private func triggerEasterEgg() {
        egg.nextQuote()
        withAnimation(.easeInOut(duration: 0.3)) { egg.isVisible = true }
    }

    // MARK: - Clock timer

    /// Updates once a minute, exactly ON the minute.
    ///
    /// The text only changes by the minute ("22 min left"), and bells always
    /// land on a whole minute, so a tick at :00 flips the header the moment
    /// the bell rings. It used to tick every second, redrawing the header 60
    /// times for each change anyone could see; the progress bar's per-second
    /// movement was a tenth of a point. Now it steps about 1/50th of the bar
    /// a minute, with the bar's own animation smoothing each step.
    ///
    /// The Live Activity's "is school over?" check used to ride along on this
    /// timer too. It now runs at the last bell and on foreground instead —
    /// see LiveActivityService.scheduleEndCheck(at:).
    private func startTimer() {
        timer?.invalidate()
        var interval: TimeInterval = 60
        #if DEBUG
        // A -demoClock offset is rarely a whole number of minutes, so real
        // minute boundaries aren't the fake clock's. Screen recordings want
        // the old smooth countdown anyway.
        if DebugClock.shared.offset != 0 { interval = 1 }
        #endif
        let current = DebugClock.shared.now
        let nextMinute = Calendar.current.nextDate(
            after: current, matching: DateComponents(second: 0), matchingPolicy: .nextTime
        ) ?? current.addingTimeInterval(60)
        let firstFire = interval == 60
            ? Date().addingTimeInterval(nextMinute.timeIntervalSince(current))
            : Date().addingTimeInterval(1)
        let t = Timer(fire: firstFire, interval: interval, repeats: true) { _ in
            Task { @MainActor in self.now = DebugClock.shared.now }
        }
        // A little slack lets iOS batch the wake-up with others; the minute
        // text can't change in the 1 s it might wait.
        t.tolerance = interval == 60 ? 1 : 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate();          timer = nil
        longPressTimer?.invalidate(); longPressTimer = nil
    }

    // MARK: - Text

    private var todayScheduleType: ScheduleType? {
        store.bellSchedules[DateFormatter.isoDay.string(from: now)]?.scheduleType
    }

    private func scheduleLabel(suppressRegular: Bool = true) -> String? {
        guard let type = todayScheduleType else { return nil }
        if suppressRegular && type == .regular { return nil }
        return type.scheduleLabel
    }

    private func scheduleLabelFor(dayKey: String) -> String? {
        guard let type = store.bellSchedules[dayKey]?.scheduleType else { return nil }
        return type.scheduleLabel
    }

    private var primaryText: String {
        if inAPMode, case .mine(let name, _, _, _) = apExamState { return name }
        if apModeExamDone { return afterSchoolPrimary }
        if isSummerWindow {
            if let event = nextUpcomingEvent { return event.title }
            return "Enjoy summer \u{1F3DC}\u{FE0F}"
        }
        switch state.dayState {
        // When, on top: time left and the next bell. What's next, underneath.
        // The class you're sitting in goes without saying, and a class name
        // in the headline ("40 min left in Graphic Design") got cut off.
        case .inSession:
            guard let slot = state.currentSlot else { return "" }
            return "\(Int(ceil(slot.timeRemaining / 60))) min left · \(ScheduleEngine.timeString(slot.endDate))"
        case .betweenPeriods:
            guard let next = state.nextSlot else { return "" }
            return "Starts in \(Int(ceil(next.startDate.timeIntervalSince(now) / 60))) min · \(ScheduleEngine.timeString(next.startDate))"
        case .beforeSchool:
            guard let next = state.nextSlot else { return "No school today" }
            let mins = Int(ceil(next.startDate.timeIntervalSince(now) / 60))
            return mins > 30 ? "School at \(ScheduleEngine.timeString(next.startDate))" : "School in \(mins) min"
        case .afterSchool:   return afterSchoolPrimary
        case .holiday:       return "No school today"
        case .pathwaysDay:   return "Internship Day"
        case .noSchedule:
            let wd = Calendar.current.component(.weekday, from: now)
            return (wd >= 2 && wd <= 6) ? "No school today" : weekendPrimary
        case .unreadable:    return "Can't read schedule"
        }
    }

    private var afterSchoolPrimary: String {
        switch Calendar.current.component(.weekday, from: now) {
        case 6:    return "Happy Friday! \u{1F389}"
        case 7, 1: return "Enjoy the weekend!"
        default:   return "School\u{2019}s out"
        }
    }

    private var weekendPrimary: String {
        switch Calendar.current.component(.weekday, from: now) {
        case 6:    return "Happy Friday! \u{1F389}"
        case 7, 1: return "Enjoy the weekend!"
        default:   return "No school today"
        }
    }

    private var secondaryText: String? {
        if inAPMode, case .mine(_, _, let end, _) = apExamState {
            return "Until \(ScheduleEngine.timeString(end))"
        }
        if apModeExamDone { return tomorrowSecondary }
        if isSummerWindow {
            if let event = nextUpcomingEvent { return upcomingWhenText(event) }
            guard let label = orientationDateLabel else { return nil }
            return "Orientation on \(label)"
        }
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: now)
        switch state.dayState {
        case .inSession:
            // No time here — it wouldn't fit, and the next bell is already up top.
            return state.nextSlot.map { "Next: \($0.displayName)" } ?? "Last class"
        case .betweenPeriods:
            return state.nextSlot.map { "Next: \($0.displayName)" }
        case .beforeSchool:
            if let label = scheduleLabel(suppressRegular: false) { return label }
            return nil
        case .holiday:
            return store.events(on: DateFormatter.isoDay.string(from: now))
                .first { $0.isHoliday }.map { $0.title }
        case .afterSchool, .noSchedule:
            switch weekday {
            case 6:  return saturdaySecondary
            case 7:  return saturdayOrSundaySecondary
            case 1:  return sundaySecondary
            default: return tomorrowSecondary
            }
        case .pathwaysDay: return nil
        case .unreadable:  return "Tap for the La Salle calendar"
        }
    }

    // MARK: Summer Message

    private var orientationEvent: SchoolEvent? {
        store.events.first {
            $0.title.trimmingCharacters(in: .whitespaces).lowercased() == "class orientation day"
        }
    }

    private var summerMessageWindow: (start: Date, end: Date)? {
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        guard let aug1 = cal.date(from: DateComponents(year: year, month: 8, day: 1)) else { return nil }
        guard let orientation = orientationEvent else { return nil }
        let orientationDay = cal.startOfDay(for: orientation.startDate)
        guard orientationDay > aug1 else { return nil }
        return (aug1, orientationDay)
    }

    private var isSummerWindow: Bool {
        guard let window = summerMessageWindow else { return false }
        let today = Calendar.current.startOfDay(for: now)
        return today >= window.start && today < window.end
    }

    /// The next event that hasn't finished yet, scanning forward across days.
    ///
    /// This is the ONLY event lookup the pill should use. `store.events` is
    /// already sorted by start date, so the first match is the soonest one.
    /// The `endDate > now` filter is what the old `todayEvent` was missing:
    /// it returned the day's first event whether or not it had ended, so at
    /// 3:03 the pill still advertised something that finished at 3:00.
    ///
    /// All-day events carry an exclusive end (midnight the following day),
    /// so one running today stays current until the day is actually over.
    private var nextUpcomingEvent: SchoolEvent? {
        store.events.first {
            $0.category != .schedules &&
            $0.title.trimmingCharacters(in: .whitespaces).lowercased() != "summer school" &&
            $0.endDate > now
        }
    }

    /// "Today at 9:00 AM" / "Tomorrow at 8:30 AM" / "Friday at 6:00 PM".
    /// Just the when — the title is already the primary line.
    private func upcomingWhenText(_ event: SchoolEvent) -> String {
        let cal = Calendar.current
        let label = cal.isDateInToday(event.startDate)    ? "Today"
                  : cal.isDateInTomorrow(event.startDate) ? "Tomorrow"
                  : DateFormatter.shortWeekday.string(from: event.startDate)
        // All-day events have no meaningful clock time, but the day label
        // still matters now that this can point past today.
        guard !event.isAllDay else { return label }
        return "\(label) at \(ScheduleEngine.timeString(event.startDate))"
    }

    private var orientationDateLabel: String? {
        guard let orientation = orientationEvent else { return nil }
        let cal = Calendar.current
        let day = cal.component(.day, from: orientation.startDate)
        let f = DateFormatter()
        f.dateFormat = "MMMM"
        let month = f.string(from: orientation.startDate)
        return "\(month) \(day)\(ordinalSuffix(for: day))"
    }

    private func ordinalSuffix(for day: Int) -> String {
        switch day {
        case 11, 12, 13: return "th"
        default:
            switch day % 10 {
            case 1:  return "st"
            case 2:  return "nd"
            case 3:  return "rd"
            default: return "th"
            }
        }
    }

    // MARK: Event lookups

    private var saturdayLookaheadEvent: SchoolEvent? {
        let cal = Calendar.current
        guard let sat = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        return store.events(on: DateFormatter.isoDay.string(from: sat)).first { $0.category != .schedules }
    }

    private var saturdayOrSundayLookaheadEvent: SchoolEvent? {
        let cal = Calendar.current
        let todayKey = DateFormatter.isoDay.string(from: now)
        if let event = store.events(on: todayKey).first(where: { $0.category != .schedules && $0.startDate > now }) {
            return event
        }
        guard let sun = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        return store.events(on: DateFormatter.isoDay.string(from: sun)).first { $0.category != .schedules }
    }

    private var sundayLookaheadEvent: SchoolEvent? {
        let cal = Calendar.current
        let todayKey = DateFormatter.isoDay.string(from: now)
        if let event = store.events(on: todayKey).first(where: { $0.category != .schedules && $0.startDate > now }) {
            return event
        }
        guard let mon = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        return store.events(on: DateFormatter.isoDay.string(from: mon)).first { $0.category != .schedules }
    }

    private var tomorrowLookaheadEvent: SchoolEvent? {
        let cal = Calendar.current
        guard let tom = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        return store.events(on: DateFormatter.isoDay.string(from: tom)).first { $0.category != .schedules }
    }

    private var saturdaySecondary: String? { saturdayLookaheadEvent.map { upcomingEventText($0) } }
    private var saturdayOrSundaySecondary: String? { saturdayOrSundayLookaheadEvent.map { upcomingEventText($0) } }

    private var sundaySecondary: String? {
        if let event = sundayLookaheadEvent { return upcomingEventText(event) }
        let cal = Calendar.current
        guard let mon = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        let monKey = DateFormatter.isoDay.string(from: mon)
        return scheduleLabelFor(dayKey: monKey).map { "Tomorrow: \($0)" }
    }

    private var tomorrowSecondary: String? { tomorrowLookaheadEvent.map { upcomingEventText($0) } }

    // MARK: Tap target

    private var tappableEvent: SchoolEvent? { titleEvent ?? subtitleEvent }

    private var titleEvent: SchoolEvent? {
        if isSummerWindow { return nextUpcomingEvent }
        return nil
    }

    private var subtitleEvent: SchoolEvent? {
        if apModeExamDone { return tomorrowLookaheadEvent }
        if isSummerWindow {
            if let event = nextUpcomingEvent { return event.isAllDay ? nil : event }
            return orientationEvent
        }
        switch state.dayState {
        case .holiday:
            return store.events(on: DateFormatter.isoDay.string(from: now)).first { $0.isHoliday }
        case .afterSchool, .noSchedule:
            let weekday = Calendar.current.component(.weekday, from: now)
            switch weekday {
            case 6:  return saturdayLookaheadEvent
            case 7:  return saturdayOrSundayLookaheadEvent
            case 1:  return sundayLookaheadEvent
            default: return tomorrowLookaheadEvent
            }
        default: return nil
        }
    }

    private func upcomingEventText(_ event: SchoolEvent) -> String {
        let cal = Calendar.current
        let label = cal.isDateInTomorrow(event.startDate) ? "Tomorrow"
                  : cal.isDateInToday(event.startDate)   ? "Today"
                  : DateFormatter.shortWeekday.string(from: event.startDate)
        return event.isAllDay
            ? "\(label): \(event.title)"
            : "\(label): \(event.title) at \(ScheduleEngine.timeString(event.startDate))"
    }

    private func progressColor(slot: ScheduleEngine.ActiveSlot) -> Color {
        guard let config = slot.config else { return Color.lsTertiary }
        return Color.paletteColor(for: config)
    }

    private func passingProgress(nextStart: Date) -> Double {
        let dayKey = DateFormatter.isoDay.string(from: now)
        guard let schedule = store.bellSchedules[dayKey],
              let prevEnd = schedule.periods.compactMap({ p -> Date? in
                  guard let e = p.endDate(on: schedule.date), e <= now else { return nil }
                  return e
              }).max()
        else { return 0 }
        let total = nextStart.timeIntervalSince(prevEnd)
        guard total > 0 else { return 0 }
        return max(0, min(1, now.timeIntervalSince(prevEnd) / total))
    }
}

private extension DateFormatter {
    static let shortWeekday: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE"; return f
    }()
}

#Preview {
    ZStack(alignment: .top) {
        Color.lsBackground.ignoresSafeArea()
        ScheduleHeaderPill()
            .environment(CalendarStore())
            .environment(UserSettings.shared)
            .padding(.horizontal, LS.md)
            .padding(.top, LS.sm)
    }
}
