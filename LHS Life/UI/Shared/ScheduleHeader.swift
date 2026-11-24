//
//  ScheduleHeader.swift
//  LHS Life
//
//  The bar across the top of every screen: "35 min left" over "Next: Period 3",
//  "No school today", etc., with a thin line under it filling through the
//  current class in that class's color. Whatever the screen needs on the right
//  (back, the calendar zoom, phone, Settings) comes in as `trailing`, so iPhone
//  and iPad share one header.
//
//  It replaced a capsule floating in the nav bar. A capsule has nothing to line
//  up with; a bar running edge to edge, with its text at the content's left
//  edge, reads as the screen's title. It sits in a real safe-area inset, so
//  nothing has to measure it.
//
//  The next bell isn't here: it's in the Dynamic Island on iPhone and at the
//  top of the rail on iPad (iPadRail), both as a bell and a time.
//
//  EASTER EGG — hold the text for 5 seconds while it shows "No school today"
//  (holiday or noSchedule state). At 5s a haptic fires, EasterEggState.shared
//  is loaded, and EasterEggOverlay (mounted in AppTabContainer) takes over.
//  The header itself shows nothing special — the overlay covers the screen.
//

import SwiftUI

// MARK: - Schedule Header

struct ScheduleHeader<Trailing: View>: View {

    @Environment(CalendarStore.self) private var store
    @Environment(UserSettings.self) private var settings

    var onTap: (() -> Void)? = nil
    var onEventTap: ((SchoolEvent) -> Void)? = nil
    @ViewBuilder var trailing: () -> Trailing

    @State private var now: Date = Date()
    @State private var timer: Timer? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    // MARK: Easter egg — trigger only
    //
    // The header owns the 5s long-press detection and nothing else.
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

    @Environment(\.usesRailLayout) private var usesRailLayout
    @Environment(\.screenTopInset) private var topSafeArea

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: LS.sm) {
                status
                Spacer(minLength: LS.sm)
                trailing()
            }
            .padding(.horizontal, LS.md)
            .padding(.vertical, LS.xs)
            // With nothing above it (iPhone Duo's outer display keeps its
            // status bar down the side), the header met the screen's top edge.
            .padding(.top, topSafeArea < LS.md ? LS.sm : 0)
            .frame(minHeight: 52)

            progressLine
        }
        .background {
            ZStack {
                Color.lsBackground
                // Rail layout only: on iPhone the tint fills the tall area around
                // the Dynamic Island and gets loud. The line carries the color.
                if usesRailLayout, let progress {
                    progress.color.opacity(0.16)
                        .animation(.lsFade, value: progress.color)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .onAppear  { now = DebugClock.shared.now; startTimer() }
        // Back from the background: catch up now rather than at the next
        // minute tick, which could leave a stale "3 min left" for up to 59 s.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = DebugClock.shared.now }
        }
        .onDisappear { stopTimer() }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(DebugClock.shared.forcedPrimaryText ?? primaryText)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.lsPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let sub = DebugClock.shared.forcedPrimaryText != nil
                ? DebugClock.shared.forcedSecondaryText
                : secondaryText {
                Text(sub)
                    .font(.lsCaption)
                    .foregroundStyle(Color.lsSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .onTapGesture {
            // The schedule couldn't be read: the school's calendar has it.
            if state.dayState == .unreadable && !inAPMode {
                openURL(AppConstants.schoolCalendarURL)
            } else if let event = tappableEvent, let onEventTap {
                onEventTap(event)
            } else {
                onTap?()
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
    }

    // MARK: - Progress

    /// How far through the current class or passing period, and in what
    /// color. Nil when nothing is running, which leaves the bar plain.
    private var progress: (fraction: Double, color: Color)? {
        if let forced = DebugClock.shared.forcedProgress { return (forced, Color.lsBlue) }
        guard !settings.apModeEnabledToday else { return nil }
        if state.dayState == .inSession, let slot = state.currentSlot {
            return (slot.progress, progressColor(slot: slot))
        }
        if state.dayState == .betweenPeriods, let next = state.nextSlot {
            return (passingProgress(nextStart: next.startDate), Color.lsTertiary)
        }
        return nil
    }

    /// Always takes up its height, so the bar doesn't change size at the bell.
    private var progressLine: some View {
        GeometryReader { geo in
            if let progress {
                let tip = geo.size.width * progress.fraction
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.lsTertiary.opacity(0.22))
                    Rectangle()
                        .fill(progress.color)
                        .frame(width: tip)
                        .animation(.lsFade, value: progress.fraction)
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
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
        // Time left on top, what's next underneath. The class you're sitting
        // in goes without saying, and a class name in the headline ("40 min
        // left in Graphic Design") got cut off. The bell's clock time lives
        // in the Dynamic Island and the iPad rail.
        case .inSession:
            guard let slot = state.currentSlot else { return "" }
            return "\(Int(ceil(slot.timeRemaining / 60))) min left"
        case .betweenPeriods:
            guard let next = state.nextSlot else { return "" }
            return "Starts in \(Int(ceil(next.startDate.timeIntervalSince(now) / 60))) min"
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
    /// This is the ONLY event lookup the header should use. `store.events` is
    /// already sorted by start date, so the first match is the soonest one.
    /// The `endDate > now` filter is what the old `todayEvent` was missing:
    /// it returned the day's first event whether or not it had ended, so at
    /// 3:03 the header still advertised something that finished at 3:00.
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
        ScheduleHeader { EmptyView() }
            .environment(CalendarStore())
            .environment(UserSettings.shared)
    }
}
