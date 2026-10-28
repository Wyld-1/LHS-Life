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

enum CalendarViewMode { case day, month, year }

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
        withAnimation(.lsSnappy) {
            switch viewMode {
            case .day:   viewMode = .month
            case .month: viewMode = .year
            case .year:  break
            }
        }
    }
    /// SF Symbol for the zoom-out toolbar button, given `zoomOutLabel`.
    /// Static so both PhoneToolbar (which only has the label string from its
    /// config) and iPadRootView can share one mapping — they previously had
    /// byte-identical private copies.
    ///
    /// The icon shows where the button goes. Month and Year are a matched
    /// pair of small rounded squares: square.grid.month is a calendar month's
    /// ragged grid, and square.grid.4x3.fill is twelve squares — one per
    /// month. square.grid.month is iOS 27+, so earlier systems keep the 2x2.
    static func zoomSystemIcon(for label: String?) -> String {
        switch label {
        case "Month":
            if #available(iOS 27.0, *) { return "square.grid.month" }
            return "square.grid.2x2.fill"
        case "Year":  return "square.grid.4x3.fill"
        case "Day":   return "calendar.day.timeline.leading"
        default:      return "calendar"
        }
    }

    func zoomIn(to date: Date) {
        selectedDate = cal.startOfDay(for: date)
        // Drilling in from Month or Year keeps the grid's existing vertical
        // position, matching what swiping between days already does. Jumping
        // to "now" here would be wrong — the user picked a DAY, not a time.
        scrollIntent = .restore
        withAnimation(.lsSnappy) {
            switch viewMode {
            case .year:  viewMode = .month
            case .month: viewMode = .day
            case .day:   break
            }
        }
    }
    var zoomOutLabel: String? {
        switch viewMode {
        case .day:   return "Month"
        case .month: return "Year"
        case .year:  return "Day"
        }
    }
    var zoomOutAction: () -> Void {
        switch viewMode {
        case .day, .month: return { self.zoomOut() }
        case .year:        return { withAnimation(.lsSnappy) { self.viewMode = .day } }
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
    private(set) var isLoading: Bool = false
    private(set) var lastFetched: Date? = nil
    private(set) var error: AppError? = nil

    // MARK: - Memoized today state
    private var cachedTodayKey: String = ""
    private var cachedTodayIsHoliday: Bool = false
    private var cachedTodayIsPathways: Bool = false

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

    /// Installs schedules for days whose times were posted as a PICTURE.
    ///
    /// Runs after applyEvents because it needs the floor rules to have already
    /// had their say: a day like the Liturgy schedule has no parseable table,
    /// so the Professional Dress floor will have quietly filled in a REGULAR
    /// schedule. Reading the picture replaces that guess with the real bells.
    /// See ScheduleImageParser for why this reads an image at all.
    ///
    /// Only floor-sourced days are overridden. A real posted table always
    /// wins — it is authoritative and free, where this costs a download and
    /// an OCR pass.
    private func applyImageSchedules(in fetched: [SchoolEvent]) async {
        for event in fetched where event.hasBellSchedule {
            let dayKey = event.dayKey
            // Parsed from a real table already — leave it alone.
            if let existing = bellSchedules[dayKey], !Self.isFloorSchedule(existing) { continue }
            guard let url = ScheduleImageParser.imageURL(inHTML: event.htmlDescription) else { continue }
            guard let periods = await ScheduleImageParser.periods(at: url, eventID: event.id),
                  !periods.isEmpty else {
                LHSLogger.parser.error("Schedule image for \(dayKey, privacy: .public) could not be read")
                IssueReporter.report(.scheduleImage, detail: "\(dayKey): \(event.title)", subject: dayKey)
                continue
            }

            bellSchedules[dayKey] = Self.imageSchedule(for: event, periods: periods)
            LHSLogger.parser.notice(
                "Schedule for \(dayKey, privacy: .public) read from image — \(periods.count) periods"
            )
        }
        cachedTodayKey = ""
        SharedStore.write(events: events, bellSchedules: bellSchedules)
    }

    /// True for the stand-in schedules the floor rules invent when a day has
    /// no parseable table. These are guesses, and a schedule read from the
    /// day's picture is always better than a guess.
    private static func isFloorSchedule(_ schedule: BellSchedule) -> Bool {
        schedule.sourceEventID == "floor" || schedule.sourceEventID == "serve-week-floor"
    }

    private static func imageSchedule(for event: SchoolEvent, periods: [Period]) -> BellSchedule {
        BellSchedule(
            id: "\(event.id)-image",
            date: event.startDate,
            scheduleType: BellScheduleDetector.scheduleType(fromTitle: event.title),
            periods: periods,
            sourceEventID: event.id
        )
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

    /// This student's school day on `date`: when it starts and ends, and what
    /// kind of schedule it is. Nil on days without school for them —
    /// weekends, holidays, breaks and their own Pathways days. The Shortcuts
    /// actions read this, so an automation and the app always agree.
    /// The next day `period` meets, after `date` — see ScheduleEngine.nextMeeting.
    func nextMeeting(of period: Int, after date: Date = Date()) -> Date? {
        ScheduleEngine.nextMeeting(
            of: period, after: date,
            isSchoolDay: { schoolDay(on: $0) != nil },
            schedule: { bellSchedules[$0] }
        )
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
        let schedule = bellSchedules[dayKey]
        let dayEvents = events(on: dayKey)
        let cats = Set(dayEvents.filter { !$0.isAllDay && $0.category != .schedules }.map { $0.category })
        return DaySummary(scheduleType: schedule?.scheduleType, eventCategories: cats)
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
        cachedTodayKey = ""  // force todayState to recompute against the new schedule
    }

    func todayState(at date: Date = Date()) -> ScheduleEngine.ScheduleState {
        let dayKey = DateFormatter.isoDay.string(from: date)
        if dayKey != cachedTodayKey {
            cachedTodayIsHoliday  = events.contains { $0.dayKey == dayKey && $0.isHoliday }
            cachedTodayIsPathways = PathwaysService.isPathwaysDay(
                on: dayKey, events: events, graduationYear: settings.graduationYear
            )
            cachedTodayKey = dayKey
        }
        let scheduleForDay = bellSchedules[dayKey]
        return ScheduleEngine.state(
            for: date,
            schedule: scheduleForDay,
            settings: settings,
            isPathwaysDay: cachedTodayIsPathways,
            isHoliday: cachedTodayIsHoliday
        )
    }

    // MARK: - Private
    private func applyEvents(_ fetched: [SchoolEvent]) {
        // Personalizes "Class Orientation Day" to the student's grade-specific
        // time window before anything else touches the array — same UID, so
        // tap-to-detail and the notification both resolve to the same event.
        let personalized = ClassOrientationService.personalize(events: fetched, graduationYear: settings.graduationYear)
        events = personalized.sorted { $0.startDate < $1.startDate }
        var schedules: [String: BellSchedule] = [:]

        for event in events where event.hasBellSchedule {
            let parsed = bellParser.parse(from: event, graduationYear: settings.graduationYear)
            for schedule in parsed {
                if let existing = schedules[schedule.dayKey] {
                    // High-priority schedules (finals, seniorPresentation) are never
                    // overwritten by lower-priority ones. Pro Dress Day embeds a regular
                    // schedule table in its description and would otherwise clobber these.
                    let existingIsProtected = existing.scheduleType == .finals
                        || existing.scheduleType == .seniorPresentation
                    let incomingIsHigher = schedule.scheduleType == .finals
                        || schedule.scheduleType == .seniorPresentation
                    if existingIsProtected && !incomingIsHigher { continue }
                }
                schedules[schedule.dayKey] = schedule
            }
        }
        // Post-processing: bare schedule-marker floor rule. Runs BEFORE the
        // Pro Dress floor rule below on purpose — a day can have both a Pro
        // Dress event AND a specific schedule marker (e.g. "Odd Block
        // Schedule", or the Mass of the Holy Spirit day, which is itself both
        // Pro Dress and an early-dismissal schedule day). The specific,
        // title-matched schedule should always win over Pro Dress's generic
        // "just assume Regular" fallback, not get overwritten by it.
        //
        // LaSalle's real feed confirms routine days carry a CATEGORIES:Schedules
        // marker event with NO description at all — only special days (Late
        // Start, Early Release, etc. that need explanation) get a real time
        // table. Without this, hasBellSchedule correctly detects the day as a
        // schedule day but BellScheduleParser has nothing to parse, so the day
        // silently gets zero periods. Tries the three standard schedule types
        // in order, most-specific title match first — each guards against the
        // others' keywords so a genuinely different/special variant (anything
        // with "liturgy", or Regular Liturgy specifically) still falls through
        // to needing a real table rather than getting a guessed-wrong synthetic one.
        for event in fetched where event.hasBellSchedule {
            let dayKey = event.dayKey
            guard schedules[dayKey] == nil else { continue }
            let t = event.title.lowercased()
            guard !t.contains("liturgy") else { continue }

            let periods: [Period]?
            let scheduleType: ScheduleType?
            if t.contains("odd") && t.contains("block") {
                periods = FinalExamParser.oddBlockPeriods(for: event.startDate, sourceID: "floor")
                scheduleType = .oddBlock
            } else if t.contains("even") && t.contains("block") {
                periods = FinalExamParser.evenBlockPeriods(for: event.startDate, sourceID: "floor")
                scheduleType = .evenBlock
            } else if t.contains("regular") && !t.contains("block") && !t.contains("early") && !t.contains("late") {
                periods = FinalExamParser.regularPeriods(for: event.startDate, sourceID: "floor")
                scheduleType = .regular
            } else {
                periods = nil
                scheduleType = nil
            }
            guard let periods, let scheduleType else { continue }

            let isPathways = PathwaysService.isPathwaysDay(
                on: dayKey, events: fetched, graduationYear: settings.graduationYear
            )
            guard !isPathways else { continue }
            schedules[dayKey] = BellSchedule(
                id: "\(scheduleType.rawValue)-floor-\(dayKey)",
                date: event.startDate,
                scheduleType: scheduleType,
                periods: periods,
                sourceEventID: "floor"
            )
        }

        // Post-processing: Pro Dress floor rule.
        // If a day has a Professional Dress event but still no schedule after
        // everything above (real parsing, and the specific-marker floor rule
        // just above), school is in session — apply a regular schedule as the
        // absolute last-resort floor. Exception: Pathways Day students have
        // no regular schedule.
        let proDressDays = fetched
            .filter { $0.isProfessionalDress }
            .map { DateFormatter.isoDay.string(from: $0.startDate) }
        for dayKey in proDressDays where schedules[dayKey] == nil {
            let isPathways = PathwaysService.isPathwaysDay(
                on: dayKey, events: fetched, graduationYear: settings.graduationYear
            )
            guard !isPathways else { continue }
            let date = fetched
                .first { DateFormatter.isoDay.string(from: $0.startDate) == dayKey }
                .map { $0.startDate } ?? Date()
            schedules[dayKey] = BellSchedule(
                id: "regular-\(dayKey)",
                date: date,
                scheduleType: .regular,
                periods: FinalExamParser.regularPeriods(for: date, sourceID: "floor"),
                sourceEventID: "floor"
            )
        }

        // Days whose times were posted as a picture, using the reading saved
        // from a previous run. Synchronous and network-free, so the very
        // first frame of a launch is already right; applyImageSchedules only
        // has to do real work the first time a device sees a given picture.
        //
        // Without this, launch showed the Pro Dress floor's REGULAR schedule
        // for the ~12 seconds the fetch and OCR took — and the Live Activity,
        // started the moment the app became active, captured that wrong
        // schedule for the rest of the day. That is exactly what happened on
        // the Sep 21 Liturgy day.
        for event in fetched where event.hasBellSchedule {
            let dayKey = event.dayKey
            if let existing = schedules[dayKey], !Self.isFloorSchedule(existing) { continue }
            guard let url = ScheduleImageParser.imageURL(inHTML: event.htmlDescription),
                  let periods = ScheduleImageParser.cachedPeriods(at: url, eventID: event.id),
                  !periods.isEmpty else { continue }
            schedules[dayKey] = Self.imageSchedule(for: event, periods: periods)
        }

        // Serve-a-thon replaces this student's day outright — last, so it
        // overrides every rule above, including the floor rules that would
        // otherwise leave them looking at a regular schedule they aren't
        // attending. Only this student's grade is affected; every other
        // grade keeps whatever the feed says. See ServeAThonService.
        let myServeDays = ServeAThonService.serveDayKeys(
            events: events, graduationYear: settings.graduationYear
        )
        for dayKey in myServeDays {
            let date = events.first { $0.dayKey == dayKey }?.startDate
                ?? DateFormatter.isoDay.date(from: dayKey)
            guard let date else { continue }
            schedules[dayKey] = ServeAThonService.schedule(on: date, dayKey: dayKey)
        }

        // Everyone NOT serving that day is in class as usual — including the
        // days the feed forgot to mark. Serve-a-thon week is exactly when
        // those markers go missing (2026-27 posts none for the soph or junior
        // days), which otherwise leaves three quarters of the school looking
        // at a blank day.
        for dayKey in ServeAThonService.allSeriesDayKeys(in: events)
        where schedules[dayKey] == nil && !myServeDays.contains(dayKey) {
            guard let date = DateFormatter.isoDay.date(from: dayKey) else { continue }
            schedules[dayKey] = BellSchedule(
                id: "regular-serve-week-\(dayKey)",
                date: date,
                scheduleType: .regular,
                periods: FinalExamParser.regularPeriods(for: date, sourceID: "serve-week-floor"),
                sourceEventID: "serve-week-floor"
            )
        }

        bellSchedules = schedules
        cachedTodayKey = ""
        SharedStore.write(events: events, bellSchedules: bellSchedules)
    }
}

// MARK: - DaySummary

struct DaySummary {
    let scheduleType: ScheduleType?
    let eventCategories: Set<EventCategory>
    var isEmpty: Bool { scheduleType == nil && eventCategories.isEmpty }
    var pillColors: [Color] {
        var colors: [Color] = []
        if let type = scheduleType { colors.append(type.pillColor) }
        for cat in eventCategories.sorted(by: { $0.rawValue < $1.rawValue }) { colors.append(cat.pillColor) }
        return colors
    }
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
