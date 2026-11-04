//
//  EventsTabView.swift
//  LHS Life
//
//  Layout:
//  VStack (background, top-aligned)
//    ├── header clearance + WeekStrip (fixed, never scrolls)
//    └── ScrollView(.vertical)
//          └── HStack(alignment: .top)
//                ├── TimeGutter (pinned left, moves vertically only)
//                └── ScrollView(.horizontal, .viewAligned)
//                      └── HStack of DayColumns (snap per day)
//
//

import SwiftUI
internal import os

// MARK: - Grid

private enum Grid {
    static let originHour  = 6
    static let endHour     = 22
    static let ppm: CGFloat = 1.1
    static let gutterWidth: CGFloat = 52
    static let totalHeight: CGFloat = CGFloat((endHour - originHour) * 60) * ppm

    static func y(for date: Date, on ref: Date) -> CGFloat {
        let cal = Calendar.current
        let h = cal.component(.hour,   from: date)
        let m = cal.component(.minute, from: date)
        return CGFloat(h * 60 + m - originHour * 60) * ppm
    }

    static func height(minutes: Double) -> CGFloat { CGFloat(minutes) * ppm }
    static var hourMarks: [Int] { Array(stride(from: originHour, through: endHour, by: 1)) }
}

// MARK: - Root

struct EventsTabView: View {
    @Environment(CalendarStore.self)   private var store
    @Environment(UserSettings.self)    private var settings
    @Environment(CalendarUIState.self) private var uiState

    var body: some View {
        Group {
            switch uiState.viewMode {
            case .day:   DayView()
            case .month: MonthView()
            case .year:  YearView()
            }
        }
        .simultaneousGesture(
            MagnificationGesture(minimumScaleDelta: 0.2)
                .onEnded { scale in
                    if scale < 0.85 { uiState.zoomOut() }
                    else if scale > 1.15 {
                        withAnimation(.lsSnappy) {
                            switch uiState.viewMode {
                            case .year:  uiState.viewMode = .month
                            case .month: uiState.viewMode = .day
                            case .day:   break
                            }
                        }
                    }
                }
        )
    }
}

// MARK: - Day View (existing calendar logic, renamed)

private struct DayView: View {
    @Environment(CalendarStore.self)   private var store
    @Environment(UserSettings.self)    private var settings
    @Environment(CalendarUIState.self) private var uiState
    @State private var selectedDetail: EventDetailItem?

    // Scroll state, deliberately separate from uiState.selectedDate.
    //
    // selectedDate is the TARGET — written by a week-strip tap, a month-view
    // tap, or a settled swipe. scrollDayOffset is the scroll view's OWN
    // position, which follows the target.
    //
    // These were previously one value: .scrollPosition took an inline Binding
    // whose get read selectedDate and whose set wrote it. That binding is
    // two-way and SwiftUI drives it during PROGRAMMATIC scrolling too, not
    // just user drags — so a tap that moved several days fired the setter
    // once per column swept, each write retargeting the scroll mid-flight.
    // It landed a day or two off. Swiping was unaffected because nothing
    // else was writing the target at the same time.
    @State private var scrollDayOffset: Int?
    @State private var isProgrammaticScroll = false

    // MARK: Vertical scroll targeting
    //
    // Captured at init, BEFORE any layout pass can report an offset, so a
    // restore reads the position the grid was actually left at rather than
    // the 0 the first pass produces.
    @State private var restoreY: CGFloat = DayScrollMemory.shared.y
    @State private var didApplyInitialScroll = false

    private static let scrollTargetID = "day-scroll-target"
    private static let gridSpace = "dayGrid"

    /// Where the single scroll anchor sits, by intent.
    private var scrollTargetY: CGFloat {
        switch uiState.scrollIntent {
        case .now:
            // Exact position of the Now bar. Centering happens via the scroll
            // anchor below, not by offsetting this.
            return Grid.y(for: DebugClock.shared.now, on: DebugClock.shared.now)
        case .event:
            guard let event = uiState.scrollToEvent else { return 0 }
            // Half an hour of lead-in, so the event lands just below the top
            // edge with a little context above it.
            return max(0, Grid.y(for: event.startDate, on: event.startDate) - Grid.ppm * 30)
        case .restore:
            return restoreY
        }
    }

    /// Now goes to the middle of the screen; everything else top-aligns.
    private var scrollAnchorPoint: UnitPoint {
        uiState.scrollIntent == .now ? .center : .top
    }

    private func applyScrollIntent(
        _ proxy: ScrollViewProxy,
        animated: Bool,
        delay: TimeInterval = 0.05
    ) {
        let anchor = scrollAnchorPoint
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if animated {
                withAnimation(.lsSnappy) {
                    proxy.scrollTo(Self.scrollTargetID, anchor: anchor)
                }
            } else {
                proxy.scrollTo(Self.scrollTargetID, anchor: anchor)
            }
            didApplyInitialScroll = true
        }
    }

    private let cal      = Calendar.current
    private let dayRange = -365...365

    private var today: Date { cal.startOfDay(for: Date()) }

    private func dayDate(_ offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: today) ?? today
    }
    private func offsetFor(_ date: Date) -> Int {
        cal.dateComponents([.day], from: today, to: cal.startOfDay(for: date)).day ?? 0
    }

    // A day counts as empty only when it has neither bell-schedule periods
    // nor any calendar events — an ordinary school day always has periods
    // to show, so this only trips on genuinely blank days (weekends with
    // nothing on them, unscheduled breaks, etc.), not "school day with no
    // extra events layered on top."
    /// The day's bell schedule was posted but couldn't be read.
    private var isSelectedDayUnreadable: Bool { store.isUnreadable(on: uiState.selectedDate) }

    /// The posted holiday on the selected day — "Veterans Day - School
    /// Holiday" — if there's no school.
    private var selectedDayHoliday: SchoolEvent? {
        store.events(on: DateFormatter.isoDay.string(from: uiState.selectedDate)).first { $0.isHoliday }
    }

    /// No bell blocks and no timed events on the grid. Schedules-category
    /// events don't count: the day view never draws them (the bells are the
    /// schedule), so a day with only those looked loaded but showed nothing.
    private var isSelectedDayGridEmpty: Bool {
        let dayKey = DateFormatter.isoDay.string(from: uiState.selectedDate)
        let noPeriods = store.bellSchedules[dayKey]?.periods.isEmpty ?? true
        let noTimed = !store.events(on: dayKey).contains { !$0.isAllDay && $0.category != .schedules }
        return noPeriods && noTimed
    }

    private var isSelectedDayEmpty: Bool {
        let dayKey = DateFormatter.isoDay.string(from: uiState.selectedDate)
        let noAllDay = !store.events(on: dayKey).contains { $0.isAllDay && $0.category != .schedules }
        return isSelectedDayGridEmpty && noAllDay
    }

    var body: some View {
        GeometryReader { geo in
            let columnWidth = geo.size.width - Grid.gutterWidth
            ZStack {
            VStack(spacing: 0) {
                // Fixed header
                // Dynamic spacing tried and failed: Color.clear.frame(height: geo.safeAreaInsets.top)
                Color.clear.frame(height: LS.contentTopInset)
                WeekStrip(selectedDate: Binding(
                    get: { uiState.selectedDate },
                    set: { uiState.selectedDate = $0 }
                ))
                    .padding(.bottom, LS.xs)

                // All-day strip — collapses when empty
                AllDayStrip(store: store, date: uiState.selectedDate, columnWidth: geo.size.width - Grid.gutterWidth) { detail in
                    selectedDetail = detail
                }

                ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    // ONE anchor, repositioned by intent, rather than a
                    // separate anchor per destination. The old version stacked
                    // a now-anchor and a conditional event-anchor in the same
                    // VStack, so adding a third (restore) would have meant
                    // ordering them all by y — this collapses that entirely.
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(width: 1, height: scrollTargetY)
                        Color.clear
                            .frame(width: 1, height: 1)
                            .id(Self.scrollTargetID)
                        Spacer(minLength: 0)
                    }
                    .frame(width: geo.size.width,
                           height: Grid.totalHeight + LS.tabBarHeight,
                           alignment: .topLeading)
                    .background(
                        GeometryReader { p in
                            Color.clear.preference(
                                key: DayScrollOffsetKey.self,
                                value: -p.frame(in: .named(Self.gridSpace)).minY
                            )
                        }
                    )
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            HStack(alignment: .top, spacing: 0) {
                                // Time gutter — outside horizontal scroll, never moves sideways
                                TimeGutter(columnWidth: columnWidth, selectedDate: uiState.selectedDate)
                                    .frame(width: Grid.gutterWidth)

                                // Day columns — horizontal snap scroll
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 0) {
                                        ForEach(dayRange, id: \.self) { offset in
                                            DayColumn(
                                                date:     dayDate(offset),
                                                store:    store,
                                                settings: settings,
                                                width:    columnWidth,
                                                onSelect: { detail in selectedDetail = detail }
                                            )
                                            .id(offset)
                                            .containerRelativeFrame(.horizontal)
                                        }
                                    }
                                    .scrollTargetLayout()
                                }
                                .scrollTargetBehavior(.viewAligned)
                                .scrollPosition(id: $scrollDayOffset)
                                .onAppear {
                                    // Mount at the target without animating
                                    // across the columns in between.
                                    scrollDayOffset = offsetFor(uiState.selectedDate)
                                }
                                .onChange(of: uiState.selectedDate) { _, date in
                                    let target = offsetFor(date)
                                    guard target != scrollDayOffset else { return }
                                    isProgrammaticScroll = true
                                    scrollDayOffset = target
                                }
                                .onChange(of: scrollDayOffset) { _, newOffset in
                                    guard let newOffset, dayRange.contains(newOffset) else { return }
                                    if isProgrammaticScroll {
                                        // Swallow the intermediate columns the
                                        // scroll sweeps through; the target
                                        // already holds the right date. Clear
                                        // the flag once we've actually landed.
                                        if newOffset == offsetFor(uiState.selectedDate) {
                                            isProgrammaticScroll = false
                                        }
                                        return
                                    }
                                    // User-driven swipe — the scroll is the
                                    // source of truth here, so publish it.
                                    let d = dayDate(newOffset)
                                    if !cal.isDate(d, inSameDayAs: uiState.selectedDate) {
                                        uiState.selectedDate = d
                                        HapticEngine.shared.tick()
                                    }
                                }
                            }
                        }
                        .padding(.top, LS.md)
                        .frame(width: geo.size.width,
                               height: Grid.totalHeight + LS.tabBarHeight - LS.md,
                               alignment: .topLeading)
                    }
                }
                .coordinateSpace(name: Self.gridSpace)
                // Pull down from the top of the grid to refetch the calendar.
                // The day grid opens scrolled to now, so this is reachable
                // after scrolling up to 6 AM — deliberate, since the calendar
                // also refreshes on every foreground and this is the manual
                // "I know it just changed" path rather than the usual one.
                .refreshable { await store.refresh() }
                .onPreferenceChange(DayScrollOffsetKey.self) { y in
                    // Don't record anything until the initial scroll has been
                    // applied — the first layout pass reports 0, which would
                    // clobber the very offset we're about to restore.
                    guard didApplyInitialScroll else { return }
                    DayScrollMemory.shared.y = max(0, y)
                }
                .onAppear {
                    applyScrollIntent(proxy, animated: false)
                }
                .onChange(of: uiState.scrollToNow) { _, _ in
                    uiState.scrollIntent = .now
                    applyScrollIntent(proxy, animated: true)
                }
                .onChange(of: uiState.scrollToEvent) { _, event in
                    guard event != nil else { return }
                    uiState.scrollIntent = .event
                    // Delay lets selectedDate snap the horizontal scroll and
                    // the anchor settle at its new y before we chase it.
                    applyScrollIntent(proxy, animated: true, delay: 0.15)
                }
                } // ScrollViewReader
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.lsBackground)

            // Screen-relative overlay — centers on the actual visible
            // viewport (this outer ZStack's geo), not on the tall scrolled
            // grid content behind it, so it's always dead-center regardless
            // of scroll position. Purely visual (allowsHitTesting false) and
            // scrolling stays fully enabled underneath — nothing here
            // intercepts or restricts it.
            //
            // Vertical band is an ESTIMATE, not a measurement: the actual
            // top (WeekStrip's real height) and bottom (the Homework
            // accessory/FAB, which lives in a sibling view — PhoneLayout/
            // AppDock — entirely outside what this view can see or measure)
            // aren't available here. If it's off, these two padding numbers
            // are the ones to nudge.
            if isSelectedDayUnreadable {
                // Shown whatever else is on the day — the posting the schedule
                // was in is itself an event — and tappable, unlike the empty
                // state below: the link is the whole point.
                VStack {
                    Spacer(minLength: 0)
                    UnreadableDayView()
                    Spacer(minLength: 0)
                }
                .padding(.top, LS.contentTopInset + 96)
                .padding(.bottom, 150)
            } else if let holiday = selectedDayHoliday, isSelectedDayGridEmpty {
                VStack {
                    Spacer(minLength: 0)
                    NoSchoolDayView(holiday: holiday.title,
                                    isToday: Calendar.current.isDate(uiState.selectedDate, inSameDayAs: DebugClock.shared.now))
                    Spacer(minLength: 0)
                }
                .padding(.top, LS.contentTopInset + 96)
                .padding(.bottom, 150)
                .allowsHitTesting(false)
            } else if isSelectedDayEmpty {
                VStack {
                    Spacer(minLength: 0)
                    EmptyDayView(dayKey: DateFormatter.isoDay.string(from: uiState.selectedDate))
                    Spacer(minLength: 0)
                }
                .padding(.top, LS.contentTopInset + 96)
                .padding(.bottom, 150)
                .allowsHitTesting(false)
            }
            }
        }
        .ignoresSafeArea(edges: .top)
        .sheet(item: $selectedDetail) { detail in
            EventDetailSheet(item: detail)
        }
    }
}

// MARK: - Empty Day View
// Shown instead of the scrollable grid when the selected day has neither
// bell-schedule periods nor calendar events — a static, non-scrolling
// page rather than an empty scroll view with nothing to find in it.
// Message is picked pseudo-randomly per day (stable within a session via
// the day's own hash, so it doesn't change on every re-render) from a
// small rotating list, matching the app's existing lightly-playful voice
// elsewhere (e.g. ScheduleHeaderPill's "Happy Friday! 🎉").

private struct EmptyDayView: View {
    let dayKey: String

    private static let messages = [
        "No events today",
        "Nothing on the calendar",
        "All quiet today",
        "Nothing scheduled",
        "Free day",
        "Not a thing on here",
        "Clear skies ahead",
    ]

    private var message: String {
        let index = abs(dayKey.hashValue) % Self.messages.count
        return Self.messages[index]
    }

    var body: some View {
        VStack(spacing: LS.sm) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Color.lsTertiary)
            Text(message)
                .font(.lsHeadline)
                .foregroundStyle(Color.lsSecondary)
        }
    }
}

// MARK: - No School Day View
// A day the calendar posts as a holiday or a day off. Without this the day
// view was blank — the holiday is a Schedules-category event, which the grid
// never draws — and looked like it hadn't loaded. Same look as EmptyDayView;
// the holiday's own name underneath, as the school website shows it.

private struct NoSchoolDayView: View {
    let holiday: String
    let isToday: Bool

    var body: some View {
        VStack(spacing: LS.sm) {
            Image(systemName: "book.closed")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Color.lsTertiary)
            Text(isToday ? "No school today" : "No school")
                .font(.lsHeadline)
                .foregroundStyle(Color.lsSecondary)
            Text(holiday)
                .font(.lsCaption)
                .foregroundStyle(Color.lsTertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, LS.lg)
    }
}

// MARK: - Unreadable Day View
// A school day whose bell schedule was posted but couldn't be read. Laid out
// like EmptyDayView, on a card so it reads over whatever events the day has,
// with a link to the school's own calendar — the source of truth the app
// failed to read. The app never shows a guessed schedule instead.

private struct UnreadableDayView: View {
    var body: some View {
        VStack(spacing: LS.sm) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Color.lsTertiary)
            Text("Couldn't read this day's\nbell schedule")
                .font(.lsHeadline)
                .foregroundStyle(Color.lsSecondary)
                .multilineTextAlignment(.center)
            Link(destination: AppConstants.schoolCalendarURL) {
                Text("Open the La Salle calendar")
                    .font(.lsCaption.weight(.semibold))
                    .foregroundStyle(Color.lsBlue)
                    .padding(.horizontal, LS.md)
                    .frame(height: LS.chipHeight)
                    .background(Color.lsBlue.opacity(0.12))
                    .clipShape(Capsule())
            }
            .padding(.top, LS.xs)
        }
        .padding(LS.lg)
        .background(Color.lsSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.lsTertiary.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
    }
}

// MARK: - Time Gutter
// Pinned to the left of the vertical scroll.
// Hour labels + grid lines that extend into the day column area.
// columnWidth passed in so lines extend the full day column width.

private struct TimeGutter: View {
    let columnWidth: CGFloat
    let selectedDate: Date

    @State private var now: Date = Date()
    @State private var timer: Timer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Grid lines — extend rightward into day columns
            ForEach(Grid.hourMarks, id: \.self) { hour in
                let y = CGFloat((hour - Grid.originHour) * 60) * Grid.ppm
                Rectangle()
                    .fill(Color.lsTertiary.opacity(0.18))
                    .frame(width: Grid.gutterWidth + columnWidth, height: 0.5)
                    .offset(y: y)
            }

            // Hour labels
            ForEach(Grid.hourMarks, id: \.self) { hour in
                let number = hour == 0 ? "12" : hour <= 12 ? "\(hour)" : "\(hour - 12)"
                let suffix = hour < 12 ? "AM" : "PM"
                let y = CGFloat((hour - Grid.originHour) * 60) * Grid.ppm
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Spacer()
                    Text(number)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.lsPrimary.opacity(0.5))
                    Text(suffix)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.lsTertiary)
                }
                .frame(width: Grid.gutterWidth - 6)
                .offset(y: y - 9)
            }
        }
        .frame(width: Grid.gutterWidth, height: Grid.totalHeight, alignment: .topLeading)
        .onAppear {
            now = DebugClock.shared.now
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
                Task { @MainActor in self.now = DebugClock.shared.now }
            }
        }
        .onDisappear { timer?.invalidate(); timer = nil }
    }
}

// MARK: - Day Column

/// Reports the day grid's vertical scroll offset so it can be remembered
/// across view-mode switches. See DayScrollMemory.
private struct DayScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct DayColumn: View {
    let date: Date
    let store: CalendarStore
    let settings: UserSettings
    let width: CGFloat
    let onSelect: (EventDetailItem) -> Void

    @State private var now: Date = Date()
    @State private var timer: Timer? = nil

    private var isToday: Bool { Calendar.current.isDate(date, inSameDayAs: DebugClock.shared.now) }
    private var dayKey: String { DateFormatter.isoDay.string(from: date) }
    private var schedule: BellSchedule? { store.bellSchedules[dayKey] }
    private var events: [SchoolEvent] { store.events(on: dayKey) }

    private var visiblePeriods: [(period: Period, start: Date, end: Date)] {
        guard let s = schedule else { return [] }
        return s.periods.compactMap { p -> (Period, Date, Date)? in
            if let num = ScheduleEngine.periodNumber(from: p.name),
               settings.config(for: num)?.isEnabled == false { return nil }
            guard let start = p.startDate(on: s.date),
                  let end   = p.endDate(on: s.date) else { return nil }
            return (p, start, end)
        }.sorted { $0.1 < $1.1 }
    }

    private var timedEvents: [SchoolEvent] {
        events.filter {
            $0.category != .schedules &&
            !$0.isAllDay &&
            // Zero-duration events (CalendarWiz emits a few, e.g. "Mass of
            // the Holy Spirit" at 10:15–10:15) describe no span of time, so
            // they have nothing meaningful to occupy on a time grid. They
            // also break the greedy column assignment below, which reasons
            // entirely in start < end comparisons.
            $0.endDate > $0.startDate
        }
    }

    // Greedy column assignment for timed events, period-aware.
    // Periods implicitly own column 0 for their full duration.
    // Events that overlap any period start at column 1;
    // events that don't overlap any period start at column 0.
    private var layoutEvents: [(event: SchoolEvent, col: Int, totalCols: Int)] {
        let sorted = timedEvents.sorted { $0.startDate < $1.startDate }

        // Build a list of occupied time ranges per column.
        // Column 0 is pre-seeded with all visible period spans.
        var colEnds: [Date] = []

        // Pre-seed column 0 with period blocks so events can't land there if overlapping
        let periodSpans = visiblePeriods.map { ($0.start, $0.end) }
        if !periodSpans.isEmpty {
            // Column 0 is "busy" whenever any period is active.
            // We track the max end of any period overlapping each event at assignment time.
            colEnds.append(Date.distantPast) // placeholder; overlap checked below
        }

        var assignments: [(event: SchoolEvent, col: Int)] = []

        for event in sorted {
            // Check if this event overlaps any period
            let overlappsPeriod = periodSpans.contains { start, end in
                event.startDate < end && event.endDate > start
            }

            if overlappsPeriod {
                // Must go to column 1+
                // Find first column >= 1 that's free
                if colEnds.count < 2 { colEnds.append(Date.distantPast) }
                var placed = false
                for i in 1..<colEnds.count {
                    if event.startDate >= colEnds[i] {
                        colEnds[i] = event.endDate
                        assignments.append((event, i))
                        placed = true
                        break
                    }
                }
                if !placed {
                    colEnds.append(event.endDate)
                    assignments.append((event, colEnds.count - 1))
                }
            } else {
                // No period overlap — greedy from column 0
                var placed = false
                for i in 0..<colEnds.count {
                    if event.startDate >= colEnds[i] {
                        colEnds[i] = event.endDate
                        assignments.append((event, i))
                        placed = true
                        break
                    }
                }
                if !placed {
                    if colEnds.isEmpty {
                        colEnds.append(event.endDate)
                        assignments.append((event, 0))
                    } else {
                        colEnds.append(event.endDate)
                        assignments.append((event, colEnds.count - 1))
                    }
                }
            }
        }

        // Second pass: how many columns each event shares its space with.
        //
        // Counted per CLUSTER — every event linked to this one through a chain
        // of overlaps — not just the events that overlap it directly. Counting
        // directly gave neighbours in the same column different widths: an
        // 8–9 AM event overlapping only the classes got half the day, while
        // the 9 AM–3 PM event below it in the SAME column got a third, so the
        // column visibly jogged sideways. One count per cluster keeps every
        // column straight.
        var clusterOf = Array(0..<assignments.count)
        func root(_ i: Int) -> Int {
            var i = i
            while clusterOf[i] != i { clusterOf[i] = clusterOf[clusterOf[i]]; i = clusterOf[i] }
            return i
        }
        // Events that sit beside the classes are linked too, even if they
        // never overlap each other: they share the classes' column, so they
        // must agree on its width or the class blocks change width halfway
        // down the day.
        let besideClasses = assignments.map { item in
            periodSpans.contains { start, end in
                item.event.startDate < end && item.event.endDate > start
            }
        }
        for i in assignments.indices {
            for j in assignments.indices where j > i {
                let a = assignments[i].event, b = assignments[j].event
                let overlap = a.startDate < b.endDate && a.endDate > b.startDate
                if overlap || (besideClasses[i] && besideClasses[j]) {
                    clusterOf[root(j)] = root(i)
                }
            }
        }

        // Events beside the classes already start at column 1, so the
        // classes' column 0 is counted without any special case.
        var maxColInCluster: [Int: Int] = [:]
        for (i, item) in assignments.enumerated() {
            maxColInCluster[root(i)] = max(maxColInCluster[root(i)] ?? 0, item.col)
        }

        // Capped at maxColumns. Past that, extra events share the last column
        // rather than being pushed off the right edge where they can't be seen
        // (the Picture Day sliver). Overlapping is preferable to invisible.
        return assignments.enumerated().map { i, item in
            let totalCols = min((maxColInCluster[root(i)] ?? 0) + 1, Self.maxColumns)
            let col = min(item.col, Self.maxColumns - 1)
            return (item.event, col, totalCols)
        }
    }

    /// Hard ceiling on side-by-side columns, the classes included. Four
    /// leaves room for three events beside the classes, which covers every
    /// busy day in the 2026–27 calendar (Homecoming week peaks at three).
    /// On an iPhone that's about 83pt a column: tight, so event titles wrap
    /// onto more lines as their blocks get narrower (see EventBlock).
    private static let maxColumns = 4

    /// Fixed height for the Now row, so its centered line can be positioned
    /// exactly on the current time. Must comfortably fit the "Now" pill.
    private static let nowRowHeight: CGFloat = 16

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: Grid.totalHeight)

            // Period blocks — narrowed to one column when timed events run
            // alongside, matching however many columns those events use.
            ForEach(visiblePeriods, id: \.period.id) { item in
                let sharedCols = layoutEvents
                    .filter { ev in
                        ev.col > 0 &&
                        ev.event.startDate < item.end &&
                        ev.event.endDate > item.start
                    }
                    .map(\.totalCols)
                    .max()
                let effectiveWidth = sharedCols.map { (width - LS.sm) / CGFloat($0) - LS.sm / 2 } ?? width
                PeriodBlock(
                    period:   item.period,
                    start:    item.start,
                    end:      item.end,
                    date:     date,
                    now:      now,
                    isToday:  isToday,
                    settings: settings,
                    onTap: {
                        onSelect(.period(
                            item.period,
                            config: ScheduleEngine.periodNumber(from: item.period.name)
                                .flatMap { settings.config(for: $0) },
                            start: item.start,
                            end: item.end,
                            scheduleLabel: schedule?.scheduleType.scheduleLabel ?? "schedule"
                        ))
                    }
                )
                .padding(.leading, 4)
                .padding(.trailing, LS.sm)
                .frame(width: effectiveWidth)
                .offset(y: Grid.y(for: item.start, on: date))
            }

            // Timed event blocks with overlap layout
            ForEach(layoutEvents, id: \.event.id) { item in
                let colWidth = (width - LS.sm) / CGFloat(item.totalCols)
                let rawOffset = CGFloat(item.col) * colWidth + (item.col > 0 ? 2 : 4)
                let blockWidth = colWidth - (item.col > 0 ? 2 : 0)
                // Defensive clamp. Nothing in layoutEvents should produce an
                // offset past the column edge now that columns are capped,
                // but a stray sliver rendered off the right edge is exactly
                // the failure this prevents, and it costs one max/min.
                let xOffset = min(max(rawOffset, 0), max(0, width - blockWidth))
                EventBlock(event: item.event, onTap: { onSelect(.schoolEvent(item.event)) })
                    .frame(width: blockWidth)
                    .offset(x: xOffset, y: Grid.y(for: item.event.startDate, on: date))
            }

            // Time scrubber — line with a "Now" capsule at the trailing
            // end. Line and capsule share one HStack so they vertically
            // center on the same axis via SwiftUI's default center alignment.
            //
            // The row is given an EXPLICIT height and offset by half of it,
            // because .offset(y:) positions a view's TOP edge while this row
            // is taller than the line inside it. The "Now" pill is ~15pt tall
            // (9pt text + 2pt padding each side); the line is 3pt and centers
            // within that. So offsetting by Grid.y(now) alone put the TOP of
            // the 15pt row on the current time and left the line itself ~7pt
            // below it — and at Grid.ppm (1.1pt per minute) 7pt is about six
            // minutes. The line crossed each hour rule roughly six minutes
            // before the clock did, which is exactly the "runs early" symptom.
            //
            // Everything else on the grid (period blocks, event blocks, hour
            // rules) is top-aligned, so only this row — the one thing that
            // must center on its y — needed the correction.
            if isToday {
                HStack(spacing: -4) {
                    Capsule()
                        .fill(Color.lsDestructive)
                        .frame(maxWidth: .infinity)
                        .frame(height: 3)
                    Text("Now")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.lsDestructive)
                        .clipShape(Capsule())
                }
                .padding(.trailing, LS.sm)
                .shadow(color: Color.lsDestructive, radius: 2)
                .frame(width: width, height: Self.nowRowHeight, alignment: .leading)
                .offset(y: Grid.y(for: now, on: date) - Self.nowRowHeight / 2)
                .animation(.linear(duration: 1), value: now)
            }
        }
        .frame(width: width, height: Grid.totalHeight, alignment: .topLeading)
        .clipped()
        .onAppear {
            now = DebugClock.shared.now
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
                Task { @MainActor in self.now = DebugClock.shared.now }
            }
        }
        .onDisappear { timer?.invalidate(); timer = nil }
    }
}

// MARK: - Period Block

private struct PeriodBlock: View {
    let period: Period
    let start: Date
    let end: Date
    let date: Date
    let now: Date
    let isToday: Bool
    let settings: UserSettings
    let onTap: () -> Void

    private var blockHeight: CGFloat {
        // True height, no floor. A previous version clamped this to 22pt so a
        // 10-minute Break could contain its label — but the block's height IS
        // its duration on a time grid, so padding it made Break look like it
        // ran twice as long as it does. The label adapts to the block now
        // instead of the block adapting to the label.
        rawHeight
    }
    private var num: Int? { ScheduleEngine.periodNumber(from: period.name) }
    private var config: PeriodConfig? { num.flatMap { settings.config(for: $0) } }
    // lsSecondary, not lsTertiary, for unnumbered slots (Lunch, Break).
    // lsTertiary is #4A5168 — at a 0.30 stroke over the near-black canvas it
    // computes to roughly 2.5:1 and the border simply doesn't render to the
    // eye. lsSecondary carries the same neutral read with enough luminance
    // for the stroke and the label to both survive.
    private var color: Color { config.map { Color.paletteColor(for: $0) } ?? Color.lsSecondary }
    private var displayName: String { config?.displayName ?? period.name }
    private var isCurrent: Bool { isToday && now >= start && now < end }

    /// True for slots too short to fit the standard treatment — Break is 10
    /// minutes, which at Grid.ppm is about 11pt: shorter than its own label.
    private var isCompact: Bool { rawHeight < 22 }

    private var rawHeight: CGFloat {
        Grid.height(minutes: end.timeIntervalSince(start) / 60)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 0) {
                // Short slots get a dot instead of a capsule — a 4×3pt sliver
                // reads as a rendering artifact, a circle reads as intent.
                Group {
                    if isCompact {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                    } else {
                        Capsule()
                            .fill(color)
                            .frame(width: 4)
                            .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 4)
                Text(displayName)
                    .font(.system(
                        size: isCompact ? 9 : (blockHeight > 28 ? 13 : 11),
                        weight: .bold,
                        design: .rounded
                    ))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // No vertical padding when compact — an 11pt block has no
                    // room to spare, and the HStack centers the label anyway.
                    .padding(.vertical, isCompact ? 0 : 3)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: blockHeight)
            // Height drives the constant-rate ramp — a 50-min period barely
            // moves off blockFillTop, so seven of them stacked read as a set
            // rather than as seven competing gradients.
            //
            // stroke: false — no hairline on any block in the grid now.
            .lsBlockSurface(color, height: blockHeight, stroke: false)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Event Block

private struct EventBlock: View {
    let event: SchoolEvent
    let onTap: () -> Void

    private var blockHeight: CGFloat {
        max(Grid.height(minutes: event.endDate.timeIntervalSince(event.startDate) / 60), 18)
    }
    private var color: Color { event.category.pillColor }

    /// As many lines as the block is tall enough for, up to four. With up to
    /// four columns a block can be ~80pt wide, and a fixed two-line limit cut
    /// most titles off after a couple of words even when the block had room
    /// below for the rest.
    private var titleLineLimit: Int {
        blockHeight > 28 ? min(4, max(2, Int(blockHeight / 17))) : 1
    }

    var body: some View {
        Button(action: onTap) {
            // Top-aligned: in a tall block (a 9–3 blood drive) a centred title
            // sat in the middle of the afternoon, on top of whatever shorter
            // event shared that stretch — and read as belonging to it.
            HStack(alignment: blockHeight > 28 ? .top : .center, spacing: 0) {
                Capsule()
                    .fill(color)
                    .frame(width: 4)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 3)
                    .padding(.leading, 4)
                    .padding(.trailing, 4)
                Text(event.title)
                    .font(.system(size: blockHeight > 28 ? 13 : 11, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .lineLimit(titleLineLimit)
                    .padding(.vertical, blockHeight > 28 ? 6 : 3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: blockHeight)
            // stroke: false — events carry no hairline. The chromatic shadow
            // separates them from the canvas, and dropping the border is what
            // stops a busy day reading as a stack of outlined boxes.
            .lsBlockSurface(color, height: blockHeight, stroke: false)
            .lsTintShadow(color, opacity: 0.22)
            .padding(.trailing, 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - All-Day Strip

private struct AllDayStrip: View {
    let store: CalendarStore
    let date: Date
    let columnWidth: CGFloat
    let onSelect: (EventDetailItem) -> Void

    private var dayKey: String { DateFormatter.isoDay.string(from: date) }
    /// All-day events, and the day's holiday if it's a day off. Other
    /// Schedules-category events stay hidden — the bells are the schedule —
    /// but a holiday is news, and the school website shows it the same way.
    private var allDayEvents: [SchoolEvent] {
        store.events(on: dayKey).filter { $0.isAllDay && ($0.category != .schedules || $0.isHoliday) }
    }

    private func color(for event: SchoolEvent) -> Color { event.category.pillColor }

    var body: some View {
        if !allDayEvents.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: LS.xs) {
                    ForEach(allDayEvents, id: \.id) { event in
                        let c = color(for: event)
                        Text(event.title)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(c)
                            .lineLimit(1)
                            .padding(.horizontal, LS.sm)
                            .padding(.vertical, 5)
                            .lsBlockSurface(c, cornerRadius: LS.radiusSm, stroke: false)
                            .lsTintShadow(c, opacity: 0.22)
                            .contentShape(Rectangle())
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    onSelect(.schoolEvent(event))
                                }
                            )
                    }
                }
                .padding(.horizontal, Grid.gutterWidth)
                .padding(.vertical, LS.xs)
            }
            .frame(maxWidth: .infinity)

            Rectangle()
                .fill(Color.lsTertiary.opacity(0.2))
                .frame(height: 0.5)
        }
    }
}

// MARK: - Week Strip

struct WeekStrip: View {
    @Binding var selectedDate: Date

    private let cal = Calendar.current
    @State private var weekOffset: Int = 0

    // A paged TabView works out which page it's on from scroll offset ÷
    // width, so any width change can land it on a neighbouring page — and
    // the onChange below then treats that as the user swiping to a new week.
    //
    // iPadOS causes exactly that on every trip to the background: it lays
    // the app out again at other sizes (including the other orientation) to
    // take app-switcher snapshots. The pager came back one page early and
    // the selected day jumped back a week, every single time.
    //
    // So a page change only moves the selected day while the app is in
    // front and has been for a moment. Anything else is layout, not a
    // person, and the strip is snapped back to the selected day instead.
    @Environment(\.scenePhase) private var scenePhase
    @State private var ignorePageChangesUntil: Date = .distantPast

    private func sunday(weekOffset: Int) -> Date? {
        let today = cal.startOfDay(for: Date())
        let wd    = cal.component(.weekday, from: today)
        let toSun = -(wd - 1)
        guard let thisSunday = cal.date(byAdding: .day, value: toSun, to: today) else { return nil }
        // Use .day * 7 instead of .weekOfYear to avoid DST boundary issues
        return cal.date(byAdding: .day, value: weekOffset * 7, to: thisSunday)
    }

    private func days(for weekOffset: Int) -> [Date] {
        guard let sun = sunday(weekOffset: weekOffset) else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: sun) }
    }

    private func weekLabel(for weekOffset: Int) -> String {
        switch weekOffset {
        case -4: return "4 Weeks Ago"
        case -3: return "3 Weeks Ago"
        case -2: return "2 Weeks Ago"
        case -1: return "Last Week"
        case  0: return "This Week"
        case  1: return "Next Week"
        case  2: return "In 2 Weeks"
        case  3: return "In 3 Weeks"
        case  4: return "In 4 Weeks"
        default:
            let f = DateFormatter(); f.dateFormat = "MMM d"
            return sunday(weekOffset: weekOffset).map { "Week of \(f.string(from: $0))" } ?? ""
        }
    }

    private func offsetFor(_ date: Date) -> Int {
        guard let thisSunday = sunday(weekOffset: 0) else { return 0 }
        let wd    = cal.component(.weekday, from: date)
        let toSun = -(wd - 1)
        let selSunday = cal.date(byAdding: .day, value: toSun,
                                 to: cal.startOfDay(for: date)) ?? date
        return cal.dateComponents([.weekOfYear], from: thisSunday, to: selSunday).weekOfYear ?? 0
    }

    var body: some View {
        VStack(spacing: LS.sm) {
            Text(weekLabel(for: weekOffset))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Color.lsSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, LS.md)
                .animation(.lsSnappy, value: weekOffset)

            TabView(selection: $weekOffset) {
                ForEach(-52...52, id: \.self) { offset in
                    HStack(spacing: 0) {
                        ForEach(days(for: offset), id: \.self) { day in
                            DayChip(date: day,
                                    isSelected: cal.isDate(day, inSameDayAs: selectedDate))
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    HapticEngine.shared.tick()
                                    withAnimation(.lsSnappy) { selectedDate = day }
                                }
                        }
                    }
                    .padding(.horizontal, LS.md)
                    .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 64)
            .onChange(of: weekOffset) { oldOffset, newOffset in
                guard scenePhase == .active, Date() >= ignorePageChangesUntil else {
                    // Logged so a real iPad can confirm this is what was
                    // moving the date: filter Console.app on "week strip".
                    LHSLogger.calendarUI.notice(
                        "Ignored week strip page change \(oldOffset) → \(newOffset) (not from a swipe)"
                    )
                    return
                }
                let newDays = days(for: newOffset)
                let alreadyInWeek = newDays.contains { cal.isDate($0, inSameDayAs: selectedDate) }
                if !alreadyInWeek {
                    // Find the same weekday in the new week
                    let currentWeekday = cal.component(.weekday, from: selectedDate)
                    let target = newDays.first {
                        cal.component(.weekday, from: $0) == currentWeekday
                    } ?? (newOffset < oldOffset ? newDays.last : newDays.first)
                    if let target {
                        withAnimation(.lsSnappy) { selectedDate = target }
                        HapticEngine.shared.tick()
                    }
                }
            }

            Rectangle()
                .fill(Color.lsTertiary.opacity(0.2))
                .frame(height: 0.5)
        }
        .onAppear { weekOffset = offsetFor(selectedDate) }
        .onChange(of: selectedDate) { _, d in
            let newOffset = offsetFor(d)
            if newOffset != weekOffset {
                withAnimation(.lsSnappy) { weekOffset = newOffset }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                ignorePageChangesUntil = .distantFuture
                return
            }
            // The relayout back to full size can land just after the scene
            // turns active, so keep ignoring for a second, and re-sync at
            // both ends of that window.
            ignorePageChangesUntil = Date().addingTimeInterval(1)
            resyncToSelectedDay()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { resyncToSelectedDay() }
        }
    }

    /// Puts the pager back on the week that holds the selected day, without
    /// touching the day itself.
    private func resyncToSelectedDay() {
        let expected = offsetFor(selectedDate)
        if weekOffset != expected { weekOffset = expected }
    }
}

// MARK: - Day Chip

private struct DayChip: View {
    let date: Date
    let isSelected: Bool

    private let cal = Calendar.current
    // DebugClock, not isDateInToday: identical in normal use, and it keeps
    // the "today" ring on the right day under a -demoClock recording.
    private var isToday: Bool { cal.isDate(date, inSameDayAs: DebugClock.shared.now) }
    private var isWeekend: Bool {
        let wd = cal.component(.weekday, from: date)
        return wd == 1 || wd == 7
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(dayName)
                .font(.lsLabel)
                .foregroundStyle(isSelected ? Color.lsBlue : Color.lsTertiary)
            ZStack {
                // Recessed, not raised: the day chips sit IN the strip while
                // the event blocks float above the grid. Two different depth
                // languages, so they don't compete.
                if isSelected {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.lsBlue.opacity(0.94),
                                    Color.lsBlue
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 30, height: 30)
                        .lsRecessedCircle()
                } else if isToday {
                    Circle()
                        .fill(Color.lsBlue.opacity(0.10))
                        .frame(width: 30, height: 30)
                        .lsRecessedCircle(strength: 0.6)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.lsBlue, lineWidth: 1.5)
                                .frame(width: 30, height: 30)
                        }
                }
                Text(dayNum)
                    .font(.system(size: 15,
                                  weight: isToday || isSelected ? .bold : .regular,
                                  design: .rounded))
                    .foregroundStyle(
                        isSelected ? .white :
                        isToday    ? Color.lsBlue :
                        isWeekend  ? Color.lsSecondary :
                                     Color.lsPrimary
                    )
            }
            // Reserve the circle's footprint whether or not one is drawn.
            // Without this the ZStack collapses to the text height on
            // unselected days and inflates to 30pt on the selected one, so
            // selecting a day shoved the weekday labels and the rest of the
            // column around it.
            .frame(width: 30, height: 30)
        }
        .padding(.vertical, LS.xs)
    }

    private var dayName: String {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: date).uppercased()
    }
    private var dayNum: String {
        let f = DateFormatter(); f.dateFormat = "d"; return f.string(from: date)
    }
}

// MARK: - Segmented Pill

private struct SegmentedPill: View {
    let colors: [Color]
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                // Slight vertical gradient. At 5pt tall this is barely
                // perceptible individually, but across a month grid it stops
                // the pills reading as flat printed dashes.
                LinearGradient(
                    colors: [color, color.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(width: width, height: height)
        .clipShape(Capsule())
    }
}

// MARK: - Month View

private struct MonthView: View {
    @Environment(CalendarStore.self)   private var store
    @Environment(CalendarUIState.self) private var uiState

    private let cal = Calendar.current
    private let today = Calendar.current.startOfDay(for: Date())
    private let monthRange = -24...24  // months relative to current

    // Derive displayed month from selectedDate
    private var displayedYear: Int  { cal.component(.year,  from: uiState.selectedDate) }
    private var displayedMonth: Int { cal.component(.month, from: uiState.selectedDate) }

    private func firstOfMonth(offset: Int) -> Date {
        let base = cal.date(from: cal.dateComponents([.year, .month], from: today))!
        return cal.date(byAdding: .month, value: offset, to: base)!
    }

    private func monthOffset(for date: Date) -> Int {
        let baseComps = cal.dateComponents([.year, .month], from: today)
        let dateComps = cal.dateComponents([.year, .month], from: date)
        let baseDate  = cal.date(from: baseComps)!
        let targetDate = cal.date(from: dateComps)!
        return cal.dateComponents([.month], from: baseDate, to: targetDate).month ?? 0
    }

    @State private var scrollOffset: Int = 0

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Color.clear.frame(height: LS.contentTopInset)

                // Weekday header lifted OUT of MonthGrid and pinned here, the
                // way Apple Calendar does it — one row for the whole view
                // instead of a repeat above every month. Removes six
                // redundant rows from a year of scrolling.
                HStack(spacing: 0) {
                    ForEach(Array(Self.weekdayLabels.enumerated()), id: \.offset) { _, label in
                        Text(label)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.lsSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, LS.sm)

                Rectangle()
                    .fill(Color.lsTertiary.opacity(0.25))
                    .frame(height: 0.5)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0, pinnedViews: []) {
                            ForEach(monthRange, id: \.self) { offset in
                                MonthGrid(
                                    firstOfMonth: firstOfMonth(offset: offset),
                                    selectedDate: uiState.selectedDate,
                                    store: store,
                                    onTap: { date in uiState.zoomIn(to: date) }
                                )
                                .id(offset)
                            }
                        }
                    }
                    .onAppear {
                        let offset = monthOffset(for: uiState.selectedDate)
                        proxy.scrollTo(offset, anchor: .top)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.lsBackground)
        }
        .ignoresSafeArea(edges: .top)
    }

    private static let weekdayLabels = ["S", "M", "T", "W", "T", "F", "S"]
}

// MARK: - Month Grid (one calendar month)

private struct MonthGrid: View {
    let firstOfMonth: Date
    let selectedDate: Date
    let store: CalendarStore
    let onTap: (Date) -> Void

    private let cal = Calendar.current
    private let today = Calendar.current.startOfDay(for: Date())

    private var monthTitle: String {
        let f = DateFormatter()
        f.dateFormat = "MMMM"
        return f.string(from: firstOfMonth)
    }
    private var yearTitle: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy"
        return f.string(from: firstOfMonth)
    }
    private var isCurrentYear: Bool {
        cal.component(.year, from: firstOfMonth) == cal.component(.year, from: today)
    }

    private var days: [Date?] {
        // Pad to start on Sunday
        let wd = cal.component(.weekday, from: firstOfMonth) - 1
        var result: [Date?] = Array(repeating: nil, count: wd)
        let range = cal.range(of: .day, in: .month, for: firstOfMonth)!
        for d in range {
            result.append(cal.date(byAdding: .day, value: d - 1, to: firstOfMonth))
        }
        // Pad to complete last row
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Month header. Toned off pure white — at 20pt bold across a year
            // of scrolling it was shouting louder than the day numbers it
            // labels. Current month keeps lsBlue.
            HStack(alignment: .firstTextBaseline, spacing: LS.xs) {
                Text(monthTitle)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(isCurrentMonth ? Color.lsBlue : Color.lsSecondary)
                if !isCurrentYear {
                    Text(yearTitle)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.lsTertiary)
                }
            }
            .padding(.horizontal, LS.md)
            .padding(.top, LS.lg)
            .padding(.bottom, LS.sm)

            // Week rows, each preceded by a full-bleed hairline. The rules
            // are what give the grid structure without adding any surface —
            // same reason Apple Calendar uses them.
            let chunks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0+7, days.count)]) }
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, week in
                Rectangle()
                    .fill(Color.lsTertiary.opacity(0.18))
                    .frame(height: 0.5)
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day {
                            MonthDayCell(
                                date: day,
                                isSelected: cal.isDate(day, inSameDayAs: selectedDate),
                                isToday: cal.isDate(day, inSameDayAs: today),
                                summary: store.summary(for: DateFormatter.isoDay.string(from: day)),
                                onTap: { onTap(day) }
                            )
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 52)
                        }
                    }
                }
            }
        }
    }

    private var isCurrentMonth: Bool {
        cal.component(.month, from: firstOfMonth) == cal.component(.month, from: today) &&
        cal.component(.year,  from: firstOfMonth) == cal.component(.year,  from: today)
    }
}

// MARK: - Month Day Cell

private struct MonthDayCell: View {
    let date: Date
    let isSelected: Bool
    let isToday: Bool
    let summary: DaySummary
    let onTap: () -> Void

    private let cal = Calendar.current
    private var isWeekend: Bool {
        let wd = cal.component(.weekday, from: date)
        return wd == 1 || wd == 7
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if isSelected {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.lsBlue.opacity(0.94),
                                    Color.lsBlue
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 32, height: 32)
                        .lsRecessedCircle()
                } else if isToday {
                    Circle()
                        .fill(Color.lsBlue.opacity(0.10))
                        .frame(width: 32, height: 32)
                        .lsRecessedCircle(strength: 0.6)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.lsBlue, lineWidth: 1.5)
                                .frame(width: 32, height: 32)
                        }
                }
                Text("\(cal.component(.day, from: date))")
                    .font(.system(size: 17,
                                  weight: isToday || isSelected ? .bold : .regular,
                                  design: .rounded))
                    .foregroundStyle(
                        isSelected ? .white :
                        isToday    ? Color.lsBlue :
                        isWeekend  ? Color.lsSecondary :
                                     Color.lsPrimary
                    )
            }
            // Fixed footprint — same reason as the week strip's DayChip: the
            // circle must not change the cell's internal layout, or selecting
            // a day pushes its summary pill down relative to its neighbours'.
            .frame(width: 32, height: 32)

            // Segmented pill — collapses when no events
            if !summary.isEmpty {
                SegmentedPill(
                    colors: summary.pillColors,
                    width: summary.pillColors.count == 1 ? 22 : CGFloat(summary.pillColors.count) * 11,
                    height: 5
                )
            } else {
                Color.clear.frame(height: 5)
            }
        }
        .padding(.vertical, LS.sm)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture {
            HapticEngine.shared.tick()
            onTap()
        }
    }
}

// MARK: - Year View

private struct YearView: View {
    @Environment(CalendarStore.self)   private var store
    @Environment(CalendarUIState.self) private var uiState

    private let cal   = Calendar.current
    private let today = Calendar.current.startOfDay(for: Date())
    private let yearRange = -3...3

    private func year(for offset: Int) -> Int {
        cal.component(.year, from: today) + offset
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Color.clear.frame(height: LS.contentTopInset)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: LS.xl) {
                            ForEach(yearRange, id: \.self) { offset in
                                YearGrid(year: year(for: offset),
                                         store: store,
                                         availableWidth: geo.size.width) { date in
                                    uiState.zoomIn(to: date)
                                }
                                .id(offset)
                            }
                        }
                        .padding(.bottom, LS.tabBarHeight + LS.lg)
                    }
                    .onAppear {
                        proxy.scrollTo(0, anchor: .top) // current year is offset 0
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.lsBackground)
        }
        .ignoresSafeArea(edges: .top)
    }
}

// MARK: - Year Grid (one full year, 3-column)

private struct YearGrid: View {
    let year: Int
    let store: CalendarStore
    /// Width of the whole view, so the day cells can be sized to fit rather
    /// than assumed.
    let availableWidth: CGFloat
    let onTap: (Date) -> Void

    private let cal   = Calendar.current
    private let today = Calendar.current.startOfDay(for: Date())
    private let cols  = 3

    /// Day cells used to be a fixed 18pt, which made each mini-month exactly
    /// 7 × 18 = 126pt wide no matter the device. Three of those plus the
    /// gutters needed 426pt on a screen that is 402pt, so the outer columns
    /// ran off both edges and the year label looked cut off — it read as
    /// "smashed against the bezel" but was really overflow.
    ///
    /// Derived from the real width instead: subtract the outer padding and
    /// the two gaps between columns, split what's left three ways, then seven
    /// ways again for the days of the week. Capped so a wide iPad window
    /// doesn't inflate 8pt numerals inside enormous cells.
    private var daySize: CGFloat {
        let gutters = (LS.sm * 2) + (LS.sm * CGFloat(cols - 1))
        let perMonth = (availableWidth - gutters) / CGFloat(cols)
        return min(floor(perMonth / 7 * 10) / 10, 22)
    }

    private var isCurrentYear: Bool { year == cal.component(.year, from: today) }

    private func firstOfMonth(_ month: Int) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: 1))!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LS.md) {
            // Year label
            Text(String(format: "%d", year))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(isCurrentYear ? Color.lsBlue : Color.lsPrimary)
                .padding(.horizontal, LS.sm)

            Rectangle()
                .fill(Color.lsTertiary.opacity(0.2))
                .frame(height: 0.5)

            // 4 rows × 3 months
            let months = Array(1...12)
            let rows = stride(from: 0, to: 12, by: cols).map { Array(months[$0..<min($0+cols, 12)]) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                // .top matters: HStack defaults to .center, so a 5-row month
                // (Feb) got vertically centered against a 6-row neighbor and
                // its title sat visibly lower than the months beside it.
                HStack(alignment: .top, spacing: LS.sm) {
                    ForEach(row, id: \.self) { month in
                        MiniMonthView(
                            firstOfMonth: firstOfMonth(month),
                            store: store,
                            today: today,
                            daySize: daySize,
                            onTap: onTap
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, LS.sm)
            }
        }
    }
}

// MARK: - Mini Month (year view cell)

private struct MiniMonthView: View {
    let firstOfMonth: Date
    let store: CalendarStore
    let today: Date
    let daySize: CGFloat
    let onTap: (Date) -> Void

    private let cal = Calendar.current

    private var monthName: String {
        let f = DateFormatter(); f.dateFormat = "MMM"; return f.string(from: firstOfMonth)
    }
    private var isCurrentMonth: Bool {
        cal.component(.month, from: firstOfMonth) == cal.component(.month, from: today) &&
        cal.component(.year,  from: firstOfMonth) == cal.component(.year,  from: today)
    }
    private var days: [Date?] {
        let wd = cal.component(.weekday, from: firstOfMonth) - 1
        var result: [Date?] = Array(repeating: nil, count: wd)
        let range = cal.range(of: .day, in: .month, for: firstOfMonth)!
        for d in range { result.append(cal.date(byAdding: .day, value: d - 1, to: firstOfMonth)) }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(monthName)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(isCurrentMonth ? Color.lsBlue : Color.lsSecondary)

            let chunks = stride(from: 0, to: days.count, by: 7)
                .map { Array(days[$0..<min($0+7, days.count)]) }
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day {
                            let isToday = cal.isDate(day, inSameDayAs: today)
                            ZStack {
                                if isToday {
                                    Circle()
                                        .fill(Color.lsBlue)
                                        .frame(width: daySize, height: daySize)
                                }
                                Text("\(cal.component(.day, from: day))")
                                    .font(.system(size: 8, weight: isToday ? .bold : .regular, design: .rounded))
                                    .foregroundStyle(isToday ? .white : Color.lsPrimary)
                            }
                            .frame(width: daySize, height: daySize)
                            .contentShape(Rectangle())
                            .onTapGesture { HapticEngine.shared.tick(); onTap(day) }
                        } else {
                            Color.clear.frame(width: daySize, height: daySize)
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    EventsTabView()
        .environment(CalendarStore())
        .environment(UserSettings.shared)
        .environment(CalendarUIState())
}
