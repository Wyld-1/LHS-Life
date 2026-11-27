//
//  DayOverrideStore.swift
//  LHS Life
//
//  Day fixes from the dashboard. When the La Salle calendar posts a day the
//  app can't read, or reads wrong, someone opens that day on the Worker's
//  dashboard and saves the right bells, "no classes", or events the calendar
//  is missing. The app reads them from /overrides.json (the app's secret, like
//  /league.json) and lets them beat whatever it parsed: see
//  ScheduleResolver.resolve(overrides:). The calendar itself is untouched.
//
//  This is what keeps a strange posting from needing an app update: the fix
//  goes in from a browser and reaches every phone on its next refresh.
//
//  No personal data goes either way: the request carries nothing about the
//  student, and the answer is the same for everyone.
//

import Foundation
import Observation
import OSLog

/// Everything /overrides.json returns.
struct DayOverrides: Codable {
    let version: Int?
    let updated: String?
    let days: [String: DayOverride]
}

/// One day's fix. Mirrors the Worker's "Day fixes" record.
struct DayOverride: Codable, Hashable {
    /// "posted": the calendar's own bells (the fix only adds events).
    /// "fixed": `schedules` replaces them. "none": no classes that day.
    let bells: String
    /// The fixed bells, under "all": a fix is for everyone. The dashboard
    /// patches days; it doesn't build per-class schedules.
    let schedules: [String: OverrideSchedule]?
    let events: [OverrideEvent]?
    /// The iCal UIDs of the calendar's events that students don't see this
    /// day. Display only: the day's bells are still read from its postings.
    let hidden: [String]?
    let note: String?
    let updated: String?

    enum Bells { case posted, fixed, none }
    var bellsKind: Bells {
        switch bells {
        case "fixed": return .fixed
        case "none":  return .none
        default:      return .posted
        }
    }

    /// The fixed schedule on `dayKey`. Nil when the day's bells aren't fixed,
    /// or the fix doesn't pass the app's checks (the dashboard runs the same
    /// checks, so this is only a guard).
    func schedule(on dayKey: String) -> BellSchedule? {
        guard bellsKind == .fixed, let chosen = schedules?["all"],
              let date = DateFormatter.isoDay.date(from: dayKey) else { return nil }
        var periods: [Period] = []
        for (i, p) in chosen.periods.enumerated() {
            guard let start = Self.time(p.start), let end = Self.time(p.end) else { return nil }
            periods.append(Period(id: "fix-\(dayKey)-\(i)", name: p.name, startTime: start, endTime: end))
        }
        let schedule = BellSchedule(
            id: "fix-\(dayKey)",
            date: date,
            scheduleType: ScheduleType(rawValue: chosen.type) ?? .custom,
            periods: periods,
            sourceEventID: "dashboard"
        )
        return ScheduleValidator.problem(with: schedule, postedText: nil) == nil ? schedule : nil
    }

    /// The events added on the dashboard, as calendar events on `dayKey`.
    /// Timed ones are school time (Pacific), like the calendar's own.
    func schoolEvents(on dayKey: String) -> [SchoolEvent] {
        guard let events, let midnight = DateFormatter.isoDay.date(from: dayKey) else { return [] }
        let ymd = dayKey.split(separator: "-").compactMap { Int($0) }
        guard ymd.count == 3 else { return [] }
        return events.compactMap { e in
            let start: Date, end: Date
            if e.allDay {
                start = midnight
                end = Calendar.current.date(byAdding: .day, value: 1, to: midnight) ?? midnight
            } else {
                guard let s = e.start.flatMap({ Self.time($0) }), let f = e.end.flatMap({ Self.time($0) }),
                      let a = Self.pacificDate(ymd, s), let b = Self.pacificDate(ymd, f) else { return nil }
                start = a; end = b
            }
            let location = e.location?.trimmingCharacters(in: .whitespaces) ?? ""
            let notes = e.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return SchoolEvent(
                id: "dashboard-\(dayKey)-\(e.id)",
                title: e.title,
                startDate: start,
                endDate: end,
                isAllDay: e.allDay,
                location: location.isEmpty ? nil : location,
                description: notes.isEmpty ? nil : notes,
                htmlDescription: nil,
                url: nil,
                category: e.category.flatMap(EventCategory.init(rawValue:)) ?? .studentActivities
            )
        }
    }

    /// `events` without the ones a day fix hides. Matched on the event's ID
    /// and the day it starts, so hiding one day never hides another.
    static func visible(_ events: [SchoolEvent], fixes: [String: DayOverride]) -> [SchoolEvent] {
        guard fixes.values.contains(where: { !($0.hidden ?? []).isEmpty }) else { return events }
        return events.filter { event in
            guard let hidden = fixes[event.dayKey]?.hidden else { return true }
            return !hidden.contains(event.id)
        }
    }

    /// "08:05" → hour 8, minute 5.
    static func time(_ text: String) -> DateComponents? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        var c = DateComponents(); c.hour = h; c.minute = m
        return c
    }

    private static func pacificDate(_ ymd: [Int], _ time: DateComponents) -> Date? {
        BellReporter.pacific.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2],
                                                       hour: time.hour, minute: time.minute))
    }
}

nonisolated struct OverrideSchedule: Codable, Hashable {
    let type: String
    let periods: [OverridePeriod]
}

nonisolated struct OverridePeriod: Codable, Hashable {
    let name: String
    let start: String
    let end: String
}

nonisolated struct OverrideEvent: Codable, Hashable {
    let id: String
    let title: String
    let allDay: Bool
    let start: String?
    let end: String?
    let location: String?
    let notes: String?
    let category: String?
}

@MainActor
@Observable
final class DayOverrideStore {

    static let shared = DayOverrideStore()

    private(set) var days: [String: DayOverride] = [:]
    private var isLoading = false

    private static let cacheURL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("day_overrides.json")

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cached = try? JSONDecoder().decode(DayOverrides.self, from: data) {
            days = cached.days
        }
    }

    /// Asks the Worker for the current fixes. True when they changed. A
    /// failed request keeps what's cached: a fix that's already on the phone
    /// stays in force offline.
    @discardableResult
    func refresh() async -> Bool {
        guard !isLoading, let url = URL(string: AppConstants.workerURL + "/overrides.json") else { return false }
        isLoading = true
        defer { isLoading = false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(AppConstants.workerSecret)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let fixes = try? JSONDecoder().decode(DayOverrides.self, from: data)
        else { return false }
        try? data.write(to: Self.cacheURL, options: .atomic)
        guard fixes.days != days else { return false }
        days = fixes.days
        LHSLogger.ical.notice("Day fixes updated — \(fixes.days.count) day(s)")
        return true
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: Self.cacheURL)
        days = [:]
    }
}
