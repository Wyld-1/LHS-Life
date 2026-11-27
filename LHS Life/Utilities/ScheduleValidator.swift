//
//  ScheduleValidator.swift
//  LHS Life
//
//  Decides whether a schedule read from the calendar can be trusted.
//
//  A parse that "succeeds" can still be wrong: on Nov 2 2026 a table missing
//  its Total column came out as Periods 0, 3 and 5 of a day posted as 1-7,
//  and every feature took it as fact — the header, the Live Activity, a
//  "Late Start" reminder built from a 9:40 first class. So a schedule is
//  checked against what its own posting claims before anything uses it, and
//  one that fails is treated as unreadable: reported, shown as such, never
//  replaced with a guess. See ScheduleResolver.
//

import Foundation

enum ScheduleValidator {

    /// Nil when `schedule` can be trusted; otherwise why not, short enough
    /// for a problem report ("posted periods 1–7, found 0, 3, 5").
    ///
    /// `postedText` is the event's description. When it declares its periods
    /// ("Regular Schedule (1-7)", "Odd Block Schedule (1,3,5,7)"), every one
    /// of them must be there; extra rows are fine (Period 0 before school, a
    /// stray template row). Without a declaration, the usual periods for the
    /// schedule's type stand in. Types without a fixed set — finals, Senior
    /// Presentation, early release, extended lunch — only get the sanity
    /// checks, so a short day that's meant to be short isn't flagged.
    static func problem(with schedule: BellSchedule, postedText: String?) -> String? {
        let periods = schedule.periods
        guard !periods.isEmpty else { return "no bell times found" }

        for p in periods {
            let start = minutes(p.startTime), end = minutes(p.endTime)
            if end <= start { return "\(p.name) ends before it starts" }
            if start < 5 * 60 || end > 18 * 60 { return "\(p.name) is outside the school day" }
            if let limit = longest(p.name), end - start > limit {
                return "\(p.name) runs \(end - start) minutes"
            }
        }

        // The rows as posted, in order, each starting once the one before
        // has ended. A misread digit in a picture (8:35 for 8:55) or a
        // time paired with the wrong row comes out as one starting before
        // the last one ends.
        for (prev, next) in zip(periods, periods.dropFirst())
        where minutes(next.startTime) < minutes(prev.endTime) {
            return "\(next.name) starts before \(prev.name) ends"
        }

        let numbers = periods.compactMap { classNumber($0.name) }
        if let repeated = Dictionary(grouping: numbers, by: { $0 }).first(where: { $0.value.count > 1 })?.key {
            return "Period \(repeated) is listed twice"
        }

        let expected = declaredPeriods(in: postedText) ?? usualPeriods(for: schedule.scheduleType)
        if let expected {
            let found = Set(numbers)
            let missing = expected.subtracting(found)
            if !missing.isEmpty {
                let foundText = found.isEmpty ? "none" : found.sorted().map(String.init).joined(separator: ", ")
                return "posted periods \(describe(expected)), found \(foundText)"
            }
        }
        return nil
    }

    /// The periods a posting says it has, from "(1-7)", "(1,3,5,7)" or
    /// "(2,4,6)" — the first such list in the text. Nil when there isn't one.
    static func declaredPeriods(in text: String?) -> Set<Int>? {
        guard let text = text?.replacingOccurrences(of: "\\", with: "") else { return nil }
        let pattern = #"\(\s*(\d{1,2}(?:\s*[-–,]\s*\d{1,2})*)\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }

        var result = Set<Int>()
        for part in text[range].split(separator: ",") {
            let ends = part.split(whereSeparator: { $0 == "-" || $0 == "–" })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if ends.count == 2, ends[0] <= ends[1], ends[1] - ends[0] < 10 {
                result.formUnion(ends[0]...ends[1])
            } else if ends.count == 1 {
                result.insert(ends[0])
            }
        }
        // A real class list has at least two classes; "(2)" in passing isn't one.
        return result.count >= 2 && result.allSatisfy({ (0...8).contains($0) }) ? result : nil
    }

    /// The periods a schedule type always has, when it has a fixed set.
    static func usualPeriods(for type: ScheduleType) -> Set<Int>? {
        switch type {
        case .regular, .regularLiturgy:      return Set(1...7)
        case .oddBlock, .oddBlockLiturgy:    return [1, 3, 5, 7]
        case .evenBlock, .evenBlockLiturgy:  return [2, 4, 6]
        default:                             return nil
        }
    }

    // MARK: - Helpers

    /// The most minutes a row can run, for the rows that have a usual
    /// length: a class (90 on block and finals days, so 3 hours is a misread
    /// hour, like 9:05–1:35 read for 9:05–10:35), lunch and break. Nil for
    /// anything else (a liturgy, an assembly, a presentation), which can run
    /// as long as the day needs.
    private static func longest(_ name: String) -> Int? {
        if classNumber(name) != nil { return 180 }
        switch name.lowercased() {
        case "lunch", "break", "passing": return 75
        default: return nil
        }
    }

    /// "Period 5" or "Period 5 Final" → 5; anything else → nil.
    static func classNumber(_ name: String) -> Int? {
        let base = name.hasSuffix(" Final") ? String(name.dropLast(" Final".count)) : name
        return ScheduleEngine.periodNumber(from: base)
    }

    private static func minutes(_ c: DateComponents) -> Int { (c.hour ?? 0) * 60 + (c.minute ?? 0) }

    /// {1,2,…,7} → "1–7"; {1,3,5,7} → "1, 3, 5, 7".
    static func describe(_ set: Set<Int>) -> String {
        let s = set.sorted()
        if s.count > 2, let first = s.first, let last = s.last, last - first + 1 == s.count { return "\(first)–\(last)" }
        return s.map(String.init).joined(separator: ", ")
    }
}
