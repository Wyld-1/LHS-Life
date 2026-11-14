//
//  CalendarStore.swift
//  LaSalle Schedule
//
//  @Observable, not the older Combine-based observation.
//  SwiftUI now re-renders ONLY views that read the specific property that changed.
//  The header timer ticking never causes EventsTabView or LunchTabView to re-render.
//

import Foundation
import Observation
import OSLog
import SwiftUI

// MARK: - CalendarUIState

enum CalendarViewMode { case day, month }

@MainActor
@Observable
final class CalendarUIState {
    var viewMode: CalendarViewMode = .day
    var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    var scrollToNow: Bool = false
    var scrollToEvent: SchoolEvent? = nil

    /// What the day grid's VERTICAL scroll should do the next time DayView
    /// appears or is retargeted. DayView is torn down and rebuilt whenever
    /// viewMode changes, so without this it always landed on the same default
    /// regardless of how the user got there.
    ///
    ///   .now     — center the Now bar (going home)
    ///   .event   — top-align 30 min before an event's start
    ///   .restore — return to wherever the grid was last left
    enum DayScrollIntent { case now, event, restore }
    var scrollIntent: DayScrollIntent = .now

    // MARK: - Stale-date correction
    //
    // When the app foregrounds after being backgrounded for more than two hours,
    // snap selectedDate to today if it's from a previous calendar day. This
    // covers the "picked up phone the next morning" case without interrupting
    // someone who backgrounds briefly during a class to check a message.
    //
    // Two hours: long enough to survive a class period, short enough that
    // you'll never wake up to yesterday.
    //
    // View mode is intentionally left alone — if they were in Month view,
    // they stay in Month view. Only the selected date resets.
    private var backgroundedAt: Date? = nil
    private let staleThreshold: TimeInterval = 2 * 60 * 60  // 2 hours

    func appDidBackground() {
        backgroundedAt = Date()
    }

    func appDidForeground() {
        guard let backgroundedAt,
              Date().timeIntervalSince(backgroundedAt) >= staleThreshold
        else { return }
        let today = Calendar.current.startOfDay(for: Date())
        guard !Calendar.current.isDate(selectedDate, inSameDayAs: today) else { return }
        selectedDate = today
        self.backgroundedAt = nil
    }

    func navigateTo(event: SchoolEvent) {
        selectedDate = Calendar.current.startOfDay(for: event.startDate)
        scrollIntent = .event
        scrollToEvent = nil  // reset first so onChange fires even for the same event
        withAnimation(.lsSnappy) { viewMode = .day }
        // Brief delay so nil propagates before setting the new value
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            scrollToEvent = event
        }
    }
    private let cal = Calendar.current

    func goToToday() {
        selectedDate = cal.startOfDay(for: Date())
        scrollIntent = .now
        scrollToNow.toggle()  // toggle so repeated taps always fire
        withAnimation(.lsSnappy) { viewMode = .day }
    }
    func zoomOut() {
        withAnimation(.lsSnappy) { viewMode = .month }
    }
    /// SF Symbol for the zoom-out toolbar button, given `zoomOutLabel`.
    /// Static so both PhoneHeader (which only has the label string from its
    /// config) and iPadRootView can share one mapping — they previously had
    /// byte-identical private copies.
    ///
    /// The icon shows where the button goes. square.grid.month is a calendar
    /// month's ragged grid; it's iOS 27+, so earlier systems keep the 2x2.
    static func zoomSystemIcon(for label: String?) -> String {
        switch label {
        case "Month":
            if #available(iOS 27.0, *) { return "square.grid.month" }
            return "square.grid.2x2.fill"
        case "Day":   return "calendar.day.timeline.leading"
        default:      return "calendar"
        }
    }

    func zoomIn(to date: Date) {
        selectedDate = cal.startOfDay(for: date)
        // Drilling in from Month keeps the grid's existing vertical
        // position, matching what swiping between days already does. Jumping
        // to "now" here would be wrong — the user picked a DAY, not a time.
        scrollIntent = .restore
        withAnimation(.lsSnappy) { viewMode = .day }
    }
    /// Day and Month toggle: the button always shows the other one.
    var zoomOutLabel: String? {
        switch viewMode {
        case .day:   return "Month"
        case .month: return "Day"
        }
    }
    var zoomOutAction: () -> Void {
        switch viewMode {
        case .day:   return { self.zoomOut() }
        case .month: return { withAnimation(.lsSnappy) { self.viewMode = .day } }
        }
    }
}

// MARK: - Day grid scroll memory

/// Last vertical offset of the day grid, remembered across view-mode
/// switches. Deliberately NOT @Observable and not stored on CalendarUIState:
/// this is written on every scroll frame, and publishing that would re-render
/// the entire events tab continuously while the user drags.
@MainActor
final class DayScrollMemory {
    static let shared = DayScrollMemory()
    var y: CGFloat = 0
    private init() {}
}

// MARK: - CalendarStore

@MainActor
@Observable
final class CalendarStore {

    // Single shared instance so the UI and App Intents (Siri/Shortcuts) always
    // read the exact same live data — no AppDependencyManager registration,
    // no timing race on background-launched intents. Same pattern UserSettings
    // already used.
    static let shared = CalendarStore()

    // MARK: - State
    private(set) var events: [SchoolEvent] = []
    private(set) var bellSchedules: [String: BellSchedule] = [:]
    /// School days whose posted schedule couldn't be read — shown as such,
    /// with a link to the La Salle calendar, and reported. See ScheduleResolver.
    private(set) var unreadableSchedules: [String: ScheduleProblem] = [:]
    private(set) var isLoading: Bool = false
    private(set) var lastFetched: Date? = nil
    private(set) var error: AppError? = nil

    // MARK: - Memoized today state
    private var cachedTodayKey: String = ""
    private var cachedTodayIsHoliday: Bool = false
    private var cachedTodayIsPathways: Bool = false
    private var cachedTodayIsUnreadable: Bool = false

    // MARK: - Dependencies
    private let iCalService: ICalService
    private let bellParser: BellScheduleParser
    private let cache: CacheService
    private let settings: UserSettings

    // MARK: - Init
    init(
        iCalService: ICalService = ICalService(),
        bellParser: BellScheduleParser = BellScheduleParser(),
        cache: CacheService = CacheService(),
        settings: UserSettings = .shared
    ) {
        self.iCalService = iCalService
        self.bellParser  = bellParser
        self.cache       = cache
        self.settings    = settings
    }

    // MARK: - Public API
    func loadAll() async {
        if let cached = cache.loadEvents() { applyEvents(cached) }
        await refresh()
    }

    /// Refresh on returning to the foreground.
    ///
    /// The calendar was previously fetched only on a cold launch, so a phone
    /// that kept the app in the background over a weekend could still be
    /// showing Friday's calendar on Monday, with no way to correct itself.
    ///
    /// The 30-second floor is only there to stop a burst of fetches when
    /// someone flicks between apps; it is far below the rate at which the
    /// posted calendar ever changes.
    func refreshOnForeground() async {
        if let last = lastFetched, Date().timeIntervalSince(last) < 30 { return }
        guard !isLoading else { return }
        await refresh()
    }

    func refresh() async {
        isLoading = true
        error = nil
        do {
            let fetched = try await fetchEventsRetryingOnce()
            cache.saveEvents(fetched)
            applyEvents(fetched)
            // Before notifications, because a day whose times come from a
            // picture still needs its reminders fired against the real bells.
            await applyImageSchedules(in: fetched)
            reportUnreadableSchedules()
            lastFetched = Date()
            LHSLogger.ical.notice("Calendar refreshed — \(fetched.count) events")
            await scheduleNotifications(for: fetched)
        } catch {
            if IssueReporter.isCancellation(error) {
                // Not a failure: whatever asked for this refresh went away.
                LHSLogger.ical.notice("Calendar refresh cancelled")
                isLoading = false
                return
            }
            self.error = AppError(underlying: error)
            LHSLogger.ical.error("Calendar refresh failed — \(String(describing: error), privacy: .public)")
            // Grouped separately on /status: "network" is the device's own
            // connection, even after a retry; "server" is CalendarWiz or the
            // feed itself, and always worth a look.
            IssueReporter.report(
                .calendarFetch,
                detail: String(describing: error),
                subject: IssueReporter.isConnectionProblem(error) ? "network" : "server"
            )
        }
        isLoading = false
    }

    /// One retry for a dropped or timed-out connection, three seconds later.
    ///
    /// The first reports from production were all of this kind: a connection
    /// lost mid-download, a timeout — phones changing networks in a hallway.
    /// A retry clears nearly all of them without the student noticing, and
    /// anything that survives it is more likely to be real.
    private func fetchEventsRetryingOnce() async throws -> [SchoolEvent] {
        do {
            return try await iCalService.fetchEvents()
        } catch let error where IssueReporter.isConnectionProblem(error) {
            LHSLogger.ical.notice("Calendar fetch hit a connection problem — retrying once")
            try await Task.sleep(for: .seconds(3))
            return try await iCalService.fetchEvents()
        }
    }

    /// Re-runs every notification schedule against the last fetched calendar.
    ///
    /// For when notification permission is granted AFTER refresh() already
    /// ran. The sign-in prompt and the first calendar load happen at the same
    /// time, and every scheduler bails out while unauthorized — so without
    /// this, a student who taps Allow gets nothing scheduled until the next
    /// refresh.
    func rescheduleNotifications() async {
        guard let fetched = cache.loadEvents() else { return }
        await scheduleNotifications(for: fetched)
    }

    private func scheduleNotifications(for fetched: [SchoolEvent]) async {
        // Called unconditionally: each one clears its own queued reminders
        // first and checks its setting after. Gating the call on the setting
        // meant switching it OFF left the already-queued reminders to fire.
        await NotificationService.scheduleProfessionalDressNotifications(for: fetched, settings: settings)
        await NotificationService.scheduleLateStartNotifications(settings: settings, store: self)
        await NotificationService.scheduleHomeGameNotifications(settings: settings, store: self)
        await NotificationService.scheduleASBNotifications(settings: settings, store: self)
        await NotificationService.scheduleAbnormalScheduleNotifications(settings: settings, store: self)
        await NotificationService.scheduleLiveActivityReminderNotifications(settings: settings, store: self)
        await NotificationService.scheduleClassOrientationNotification(events: fetched, settings: settings)
    }

    /// Reads the schedules that were posted as a PICTURE.
    ///
    /// Runs after applyEvents, for the days it couldn't read from text, and
    /// only those: a posted table is authoritative and free, where this costs
    /// a download and an OCR pass. A reading is checked like any other parse
    /// (ScheduleValidator); one that fails leaves the day unreadable. See
    /// ScheduleImageParser for why this reads an image at all.
    private func applyImageSchedules(in fetched: [SchoolEvent]) async {
        for event in fetched where event.hasBellSchedule && unreadableSchedules[event.dayKey] != nil {
            let dayKey = event.dayKey
            guard let url = ScheduleImageParser.imageURL(inHTML: event.htmlDescription) else { continue }
            guard let periods = await ScheduleImageParser.periods(at: url, eventID: event.id),
                  !periods.isEmpty else {
                LHSLogger.parser.error("Schedule image for \(dayKey, privacy: .public) could not be read")
                continue
            }
            let schedule = ScheduleResolver.imageSchedule(for: event, periods: periods)
            if let reason = ScheduleValidator.problem(with: schedule, postedText: event.description) {
                LHSLogger.parser.error("Schedule image for \(dayKey, privacy: .public) read badly: \(reason, privacy: .public)")
                unreadableSchedules[dayKey] = ScheduleProblem(dayKey: dayKey, title: event.title,
                                                              reason: "picture read badly: \(reason)")
                continue
            }
            bellSchedules[dayKey] = schedule
            unreadableSchedules[dayKey] = nil
            LHSLogger.parser.notice(
                "Schedule for \(dayKey, privacy: .public) read from image — \(periods.count) periods"
            )
        }
        cachedTodayKey = ""
        SharedStore.write(events: events, bellSchedules: bellSchedules)
    }

    /// Tells the server about every unreadable day from today on, so the
    /// dashboard shows them — upcoming ones included, while there's still
    /// time to fix the posting. IssueReporter sends each day at most once a
    /// day per phone, and the server keeps one record per day, not per phone.
    private func reportUnreadableSchedules(now: Date = Date()) {
        let today = DateFormatter.isoDay.string(from: now)
        for problem in unreadableSchedules.values where problem.dayKey >= today {
            LHSLogger.parser.error("Unreadable schedule \(problem.dayKey, privacy: .public): \(problem.reportDetail, privacy: .public)")
            IssueReporter.report(.scheduleUnreadable, detail: problem.reportDetail, subject: problem.dayKey)
        }
    }

    /// Every trace of the calendar this device has loaded: memory, the disk
    /// cache, and the app-group blob the widgets read.
    ///
    /// Part of Delete All Data. Without it, "delete my data" left the events
    /// file on disk and today's bell schedule in the widget, so the next
    /// student to sign in on a shared phone would see the previous student's
    /// schedule until the first fetch landed.
    func clearAll() {
        events = []
        bellSchedules = [:]
        unreadableSchedules = [:]
        lastFetched = nil
        error = nil
        cachedTodayKey = ""
        cachedTodayIsHoliday = false
        cachedTodayIsPathways = false
        cache.clearCache()
        SharedStore.clear()
    }

    // MARK: - Queries
    func events(on dayKey: String) -> [SchoolEvent] {
        events.filter { $0.dayKey == dayKey }.sorted { $0.startDate < $1.startDate }
    }
    func bellSchedule(for dayKey: String) -> BellSchedule? { bellSchedules[dayKey] }

    /// A day the calendar posts as a holiday or a day off ("Veterans Day -
    /// School Holiday", "Christmas Break"). Grayed like a weekend in the week
    /// strip and month view.
    func isHoliday(dayKey: String) -> Bool {
        events.contains { $0.dayKey == dayKey && $0.isHoliday }
    }

    /// This student's school day on `date`: when it starts and ends, and what
    /// kind of schedule it is. Nil on days without school for them —
    /// weekends, holidays, breaks and their own Pathways days. The Shortcuts
    /// actions read this, so an automation and the app always agree.
    /// The next day `period` meets, after `date` — see ScheduleEngine.nextMeeting.
    func nextMeeting(of period: Int, after date: Date = Date()) -> Date? {
        ScheduleEngine.nextMeeting(
            of: period, after: date,
            isSchoolDay: { schoolDay(on: $0) != nil || isUnreadable(on: $0) },
            schedule: { bellSchedules[$0] },
            isUnreadable: { unreadableSchedules[$0] != nil }
        )
    }

    /// A school day whose schedule couldn't be read, and isn't this
    /// student's day off for another reason.
    func isUnreadable(on date: Date) -> Bool {
        let dayKey = DateFormatter.isoDay.string(from: date)
        guard unreadableSchedules[dayKey] != nil else { return false }
        if events.contains(where: { $0.dayKey == dayKey && $0.isHoliday }) { return false }
        return !PathwaysService.isPathwaysDay(on: dayKey, events: events, graduationYear: settings.graduationYear)
    }

    func schoolDay(on date: Date) -> (start: Date, end: Date, scheduleName: String)? {
        let dayKey = DateFormatter.isoDay.string(from: date)
        if events.contains(where: { $0.dayKey == dayKey && $0.isHoliday }) { return nil }
        if PathwaysService.isPathwaysDay(on: dayKey, events: events,
                                         graduationYear: settings.graduationYear) { return nil }
        guard let schedule = bellSchedules[dayKey],
              let bounds = ScheduleEngine.dayBounds(schedule: schedule, settings: settings)
        else { return nil }
        return (bounds.start, bounds.end, schedule.scheduleType.scheduleLabel)
    }

    func summary(for dayKey: String) -> DaySummary {
        // Pass/fail, as in the day view: a day whose schedule couldn't be read
        // shows no events in the month view either. They can't be viewed in
        // the app that day, and the dashboard flags the day ahead of time.
        if unreadableSchedules[dayKey] != nil {
            return DaySummary(eventCount: 0)
        }
        // All-day events count too: a game or a dress-up day is worth
        // tapping into. The bell schedule itself isn't an event.
        let count = events(on: dayKey).filter { $0.category != .schedules }.count
        return DaySummary(eventCount: count)
    }

    func events(year: Int, month: Int) -> [SchoolEvent] {
        events.filter {
            let comps = Calendar.current.dateComponents([.year, .month], from: $0.startDate)
            return comps.year == year && comps.month == month
        }
    }

    /// Debug-only (screenshot tool). Injects a synthetic "Regular Schedule"
    /// for the given date using the app's own existing regular-period
    /// generator — the same one already used as the Pro Dress "floor rule"
    /// fallback — so screenshots can show a normal school day even when no
    /// real bell-schedule data is loaded for that date (e.g. over summer).
    func debugInjectRegularSchedule(for date: Date) {
        let dayKey = DateFormatter.isoDay.string(from: date)
        bellSchedules[dayKey] = BellSchedule(
            id: "debug-regular-\(dayKey)",
            date: date,
            scheduleType: .regular,
            periods: FinalExamParser.regularPeriods(for: date, sourceID: "debug"),
            sourceEventID: "debug"
        )
        unreadableSchedules[dayKey] = nil
        cachedTodayKey = ""  // force todayState to recompute against the new schedule
    }

    /// The bell the iPad rail shows at `date`. See ScheduleEngine.nextBell.
    func nextBell(at date: Date = Date()) -> ScheduleEngine.NextBell {
        let calendar = Calendar.current
        guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else {
            return .none
        }
        let nextKey = DateFormatter.isoDay.string(from: next)
        let tomorrow = ScheduleEngine.state(
            for: next,
            schedule: bellSchedules[nextKey],
            settings: settings,
            isPathwaysDay: PathwaysService.isPathwaysDay(
                on: nextKey, events: events, graduationYear: settings.graduationYear
            ),
            isHoliday: isHoliday(dayKey: nextKey),
            isUnreadable: unreadableSchedules[nextKey] != nil
        )
        return ScheduleEngine.nextBell(today: todayState(at: date), tomorrow: tomorrow)
    }

    func todayState(at date: Date = Date()) -> ScheduleEngine.ScheduleState {
        let dayKey = DateFormatter.isoDay.string(from: date)
        if dayKey != cachedTodayKey {
            cachedTodayIsHoliday  = events.contains { $0.dayKey == dayKey && $0.isHoliday }
            cachedTodayIsPathways = PathwaysService.isPathwaysDay(
                on: dayKey, events: events, graduationYear: settings.graduationYear
            )
            cachedTodayIsUnreadable = unreadableSchedules[dayKey] != nil
            cachedTodayKey = dayKey
        }
        let scheduleForDay = bellSchedules[dayKey]
        return ScheduleEngine.state(
            for: date,
            schedule: scheduleForDay,
            settings: settings,
            isPathwaysDay: cachedTodayIsPathways,
            isHoliday: cachedTodayIsHoliday,
            isUnreadable: cachedTodayIsUnreadable
        )
    }

    // MARK: - Private
    private func applyEvents(_ fetched: [SchoolEvent]) {
        // Personalizes "Class Orientation Day" to the student's grade-specific
        // time window before anything else touches the array — same UID, so
        // tap-to-detail and the notification both resolve to the same event.
        let personalized = ClassOrientationService.personalize(events: fetched, graduationYear: settings.graduationYear)
        events = personalized.sorted { $0.startDate < $1.startDate }
        // Read, never guess — see ScheduleResolver. Pictures already read on
        // an earlier run are used straight from their cache, so the first
        // frame of a launch is right; applyImageSchedules reads new ones.
        let resolved = ScheduleResolver.resolve(
            events: events,
            graduationYear: settings.graduationYear,
            parser: bellParser,
            cachedImagePeriods: { event in
                ScheduleImageParser.imageURL(inHTML: event.htmlDescription)
                    .flatMap { ScheduleImageParser.cachedPeriods(at: $0, eventID: event.id) }
            }
        )
        let schedules = resolved.schedules
        unreadableSchedules = resolved.unreadable

        bellSchedules = schedules
        cachedTodayKey = ""
        SharedStore.write(events: events, bellSchedules: bellSchedules)
    }
}

// MARK: - DaySummary

/// What Month view shows under a date.
struct DaySummary {
    /// Every event that day except the bell schedule, all-day ones included.
    let eventCount: Int
}

extension ScheduleType {
    var pillColor: Color {
        switch self {
        case .regular:                                    return Color.lsTertiary
        case .regularLiturgy:                             return Color.lsBlue
        case .oddBlock, .evenBlock:                       return Color.lsBlue
        case .oddBlockLiturgy, .evenBlockLiturgy:         return Color.lsBlue
        case .lateStart:                                  return Color.lsOrange
        case .earlyRelease, .earlyReleaseLiturgy:         return Color.lsGold
        case .extendedLunch, .special:                    return Color.lsGold
        case .assembly:                                   return Color.lsSuccess
        case .seniorPresentation:                          return Color.lsGold
        // Same green as the Service category the event itself belongs to.
        case .serveAThon:                                  return Color.lsSuccess
        case .finals:                                      return Color.lsDestructive
        case .custom, .unknown:                            return Color.lsSecondary
        }
    }
}

extension EventCategory {
    var pillColor: Color {
        switch self {
        // Tier 1 — vivid, distinct. Things students actually look for.
        case .academics:            return Color.lsGold
        case .athletics:             return Color.lsDestructive
        case .facultyStaff:         return Color.lsBlue
        case .campusMinistry:       return Color.lsPurple
        case .studentActivities:     return Color.lsOrange
        case .service:               return Color.lsSuccess
        case .visualPerformingArts:  return Color.lsRose
        case .counselingGuidance:   return Color.lsTeal
        // Tier 2 — shared muted neutral. Rare, admin-facing, students rarely
        // see these day-to-day.
        case .admissions, .advancementDevelopment, .alumni, .facilities, .parentAssociation:
            return Color.lsSecondary
        // Schedule metadata, not a real "thing happening" — stays hidden from
        // event surfaces entirely (see AllDayStrip/DayColumn filtering).
        case .schedules:              return Color.lsTertiary
        case .other:                 return Color.lsSecondary
        }
    }
}

// MARK: - AppError

struct AppError: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}
