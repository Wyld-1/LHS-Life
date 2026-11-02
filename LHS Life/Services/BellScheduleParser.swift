//
//  BellScheduleParser+FinalExamParser.swift
//  LHS Life
//
//  BellScheduleParser — parses regular/block/etc schedules from plain-text DESCRIPTION.
//  FinalExamParser    — parses the multi-column HTML finals table from X-ALT-DESC.
//

import Foundation

enum FinalExamParser {

    // MARK: - Regular Schedule Factory

    /// Standard La Salle regular schedule periods.
    /// Used as a fallback when a student has no finals on a seniors-only finals day.
    static func regularPeriods(for date: Date, sourceID: String) -> [Period] {
        func t(_ h: Int, _ m: Int) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; return c
        }
        return [
            Period(id: "\(sourceID)-reg-0",     name: "Period 0", startTime: t(6,45),  endTime: t(7,45)),
            Period(id: "\(sourceID)-reg-1",     name: "Period 1", startTime: t(8,0),   endTime: t(8,50)),
            Period(id: "\(sourceID)-reg-2",     name: "Period 2", startTime: t(8,55),  endTime: t(9,45)),
            Period(id: "\(sourceID)-reg-break", name: "Break",    startTime: t(9,45),  endTime: t(9,55)),
            Period(id: "\(sourceID)-reg-3",     name: "Period 3", startTime: t(10,0),  endTime: t(10,50)),
            Period(id: "\(sourceID)-reg-4",     name: "Period 4", startTime: t(10,55), endTime: t(11,45)),
            Period(id: "\(sourceID)-reg-lunch", name: "Lunch",    startTime: t(11,45), endTime: t(12,15)),
            Period(id: "\(sourceID)-reg-5",     name: "Period 5", startTime: t(12,20), endTime: t(13,10)),
            Period(id: "\(sourceID)-reg-6",     name: "Period 6", startTime: t(13,15), endTime: t(14,5)),
            Period(id: "\(sourceID)-reg-7",     name: "Period 7", startTime: t(14,10), endTime: t(15,0)),
        ]
    }

    /// Standard La Salle Odd Block schedule periods (1,3,5,7 meet).
    /// First bell 7:55 AM, 90-minute periods — same early start as Regular.
    static func oddBlockPeriods(for date: Date, sourceID: String) -> [Period] {
        func t(_ h: Int, _ m: Int) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; return c
        }
        return [
            Period(id: "\(sourceID)-odd-0",      name: "Period 0", startTime: t(6,45),  endTime: t(7,45)),
            Period(id: "\(sourceID)-odd-1",      name: "Period 1", startTime: t(8,0),   endTime: t(9,30)),
            Period(id: "\(sourceID)-odd-break1", name: "Break",    startTime: t(9,30),  endTime: t(9,40)),
            Period(id: "\(sourceID)-odd-3",      name: "Period 3", startTime: t(9,45),  endTime: t(11,15)),
            Period(id: "\(sourceID)-odd-lunch",  name: "Lunch",    startTime: t(11,15), endTime: t(11,45)),
            Period(id: "\(sourceID)-odd-5",      name: "Period 5", startTime: t(11,50), endTime: t(13,20)),
            Period(id: "\(sourceID)-odd-break2", name: "Break",    startTime: t(13,20), endTime: t(13,25)),
            Period(id: "\(sourceID)-odd-7",      name: "Period 7", startTime: t(13,30), endTime: t(15,0)),
        ]
    }

    /// Standard La Salle Even Block schedule periods (2,4,6 meet). This
    /// school's Even Block days always run on a late start with a built-in
    /// Advising/Clubs block — confirmed standard, not a one-off combo day,
    /// matching the real calendar's own "Late Start/ADVISING/Even Block
    /// Schedule" title convention.
    static func evenBlockPeriods(for date: Date, sourceID: String) -> [Period] {
        func t(_ h: Int, _ m: Int) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; return c
        }
        return [
            Period(id: "\(sourceID)-even-2",     name: "Period 2",       startTime: t(9,10),  endTime: t(10,40)),
            Period(id: "\(sourceID)-even-adv",   name: "Advising/Clubs", startTime: t(10,45), endTime: t(11,15)),
            Period(id: "\(sourceID)-even-lunch", name: "Lunch",          startTime: t(11,15), endTime: t(11,45)),
            Period(id: "\(sourceID)-even-4",     name: "Period 4",       startTime: t(11,50), endTime: t(13,20)),
            Period(id: "\(sourceID)-even-break", name: "Break",          startTime: t(13,20), endTime: t(13,25)),
            Period(id: "\(sourceID)-even-6",     name: "Period 6",       startTime: t(13,30), endTime: t(15,0)),
        ]
    }

    // MARK: - Entry Point

    /// Parses ALL day columns from the finals HTML table, returning one BellSchedule per day.
    /// Each iCal event embeds the full multi-day table — we extract every column
    /// so a single event (e.g. Wed's "Final Exams 1&2") also populates Tue, Thu, Fri.
    static func parseAll(html: String, event: SchoolEvent, graduationYear: Int? = nil) -> [BellSchedule] {
        let rows = extractRows(from: html)
        print("[FinalExamParser] event='\(event.title)' rows=\(rows.count) graduationYear=\(graduationYear.map(String.init) ?? "nil")")
        guard rows.count >= 3 else {
            print("[FinalExamParser] not enough rows (\(rows.count)), bailing")
            return []
        }
        let headerRow = rows[0]
        print("[FinalExamParser] header cols: \(headerRow.joined(separator: " | "))")
        var results: [BellSchedule] = []

        for (colIndex, headerCell) in headerRow.enumerated() {
            guard let date = dateFromHeader(headerCell) else {
                print("[FinalExamParser] col\(colIndex) '\(headerCell)' -> no date, skipping")
                continue
            }
            let dayKey = DateFormatter.isoDay.string(from: date)

            if let gradYear = graduationYear {
                let label     = headerCell.lowercased()
                let isSenior  = PathwaysService.schoolYear(for: date) + 1 == gradYear
                let hasFrosh  = label.contains("frosh") || label.contains("fresh")
                let hasJunior = label.contains("junior")
                let hasSenior = label.contains("senior")
                let isSeniorsOnly = hasSenior && !hasFrosh && !hasJunior

                print("[FinalExamParser] col\(colIndex) dayKey=\(dayKey) header='\(headerCell)' gradYear=\(gradYear) isSenior=\(isSenior) isSeniorsOnly=\(isSeniorsOnly) hasFrosh=\(hasFrosh) hasJunior=\(hasJunior) hasSenior=\(hasSenior)")

                if isSeniorsOnly && !isSenior {
                    print("[FinalExamParser] col\(colIndex) \(dayKey) -> non-senior on seniors-only day, synthesising regular schedule")
                    results.append(BellSchedule(
                        id: "regular-\(dayKey)",
                        date: date,
                        scheduleType: .regular,
                        periods: FinalExamParser.regularPeriods(for: date, sourceID: event.id),
                        sourceEventID: event.id
                    ))
                    continue
                }
                if (hasFrosh || hasJunior) && !hasSenior && isSenior {
                    print("[FinalExamParser] col\(colIndex) \(dayKey) -> senior on frosh/junior-only day, skipping")
                    continue  // Senior on a frosh-junior day: skip
                }
            }

            var periods: [Period] = []
            for row in rows.dropFirst(2) {
                let (timeStr, periodName) = extractPeriod(from: row, dayColIndex: colIndex)
                guard let name = periodName, !name.isEmpty,
                      !isNoise(name),
                      let (start, end) = parseTimeRange(timeStr)
                else { continue }
                periods.append(Period(
                    id: "\(event.id)-col\(colIndex)-\(periods.count)",
                    name: normalizeName(name),
                    startTime: start,
                    endTime: end
                ))
            }
            guard !periods.isEmpty else {
                print("[FinalExamParser] col\(colIndex) \(dayKey) -> 0 periods extracted, skipping")
                continue
            }

            print("[FinalExamParser] col\(colIndex) \(dayKey) -> \(periods.count) periods, type=finals")
            results.append(BellSchedule(
                id: "\(event.id)-\(dayKey)",
                date: date,
                scheduleType: .finals,
                periods: periods,
                sourceEventID: event.id
            ))
        }
        print("[FinalExamParser] done - \(results.count) schedule(s) built for '\(event.title)'")
        return results
    }

    /// Extracts a concrete Date from a header cell like "Tues., May 26 Seniors".
    /// Returns nil for empty, whitespace-only, or time-only cells.
    private static func dateFromHeader(_ cell: String) -> Date? {
        let lower = cell.lowercased()
        let monthMap: [String: Int] = [
            "jan":1,"feb":2,"mar":3,"apr":4,"may":5,"jun":6,
            "jul":7,"aug":8,"sep":9,"oct":10,"nov":11,"dec":12
        ]
        guard let month = monthMap.first(where: { lower.contains($0.key) })?.value else { return nil }
        let words = cell.components(separatedBy: CharacterSet(charactersIn: " .,\t\n"))
        guard let day = words.compactMap({ Int($0) }).first else { return nil }
        let year = Calendar.current.component(.year, from: Date())
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        comps.hour = 0; comps.minute = 0; comps.second = 0
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return cal.date(from: comps)
    }

    // MARK: - HTML Table Extraction

    /// Returns array of rows, each row is array of cell text strings.
    private static func extractRows(from html: String) -> [[String]] {
        let rowPattern = #"(?i)<tr[^>]*>(.*?)</tr>"#
        let cellPattern = #"(?i)<t[dh][^>]*>(.*?)</t[dh]>"#

        guard let rowRegex = try? NSRegularExpression(pattern: rowPattern, options: [.dotMatchesLineSeparators]),
              let cellRegex = try? NSRegularExpression(pattern: cellPattern, options: [.dotMatchesLineSeparators])
        else { return [] }

        let nsHtml = html as NSString
        let rowMatches = rowRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        return rowMatches.map { rowMatch in
            let rowContent = nsHtml.substring(with: rowMatch.range(at: 1))
            let cellMatches = cellRegex.matches(in: rowContent, range: NSRange(rowContent.startIndex..., in: rowContent))
            return cellMatches.map { cellMatch in
                let cellContent = (rowContent as NSString).substring(with: cellMatch.range(at: 1))
                return stripHTML(cellContent).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    /// Strip HTML tags and decode entities.
    private static func stripHTML(_ html: String) -> String {
        var s = html
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\,", with: ",")
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Period Extraction

    /// Given a table row and the target day column index, return (timeStr, periodName).
    /// The time column for a given day column is:
    ///   - day col 1 (Tuesday)  → time col 0
    ///   - day col 3+ (Wed–Fri) → time col 2
    private static func extractPeriod(from row: [String], dayColIndex: Int) -> (String, String?) {
        let timeColIndex = dayColIndex <= 1 ? 0 : 2
        let timeStr = row.indices.contains(timeColIndex) ? row[timeColIndex] : ""
        let period  = row.indices.contains(dayColIndex)  ? row[dayColIndex]  : nil
        return (timeStr, period)
    }

    // MARK: - Time Range Parsing

    /// Parses "8:00-9:25" → (start: DateComponents, end: DateComponents)
    private static func parseTimeRange(_ raw: String) -> (DateComponents, DateComponents)? {
        let parts = raw
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .split(separator: "-", maxSplits: 1)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2,
              let start = parseTime(parts[0]),
              let end   = parseTime(parts[1])
        else { return nil }
        return (start, end)
    }

    private static func parseTime(_ raw: String) -> DateComponents? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        var isPM: Bool? = nil
        if s.uppercased().hasSuffix("AM") { isPM = false; s = String(s.dropLast(2)) }
        if s.uppercased().hasSuffix("PM") { isPM = true;  s = String(s.dropLast(2)) }

        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        var hour = p[0], minute = p[1]

        if let pm = isPM {
            if pm  && hour < 12 { hour += 12 }
            if !pm && hour == 12 { hour = 0 }
        } else {
            if hour < 6 { hour += 12 }  // school runs 6am–4pm
        }
        var comps = DateComponents()
        comps.hour = hour; comps.minute = minute
        return comps
    }

    // MARK: - Helpers

    private static func isNoise(_ s: String) -> Bool {
        let lower = s.lowercased()
        return lower.isEmpty
            || lower == "&nbsp;"
            || lower.contains("warning bell")
            || lower.contains("senior dismissal")
            || lower.contains("senior present")
            || lower.contains("dismissal")
    }

    private static func normalizeName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower == "break"  { return "Break" }
        if lower == "lunch"  { return "Lunch" }
        return raw
    }
}

// MARK: - BellScheduleParser

final class BellScheduleParser {

    // MARK: - Entry Point

    func parse(from event: SchoolEvent, graduationYear: Int? = nil) -> [BellSchedule] {
        if event.title.lowercased().contains("senior presentation") {
            if let schedule = seniorPresentationSchedule(on: event.startDate, graduationYear: graduationYear) {
                return [schedule]
            }
            return []
        }

        let titleOrDesc = (event.title + " " + (event.description ?? "")).lowercased()
        let looksLikeFinals = event.title.lowercased().contains("final")
            || titleOrDesc.contains("final exam schedule")
        if let html = event.htmlDescription, looksLikeFinals {
            let schedules = FinalExamParser.parseAll(html: html, event: event, graduationYear: graduationYear)
            if !schedules.isEmpty { return schedules }
        }
        if let schedule = parseSingle(from: event) { return [schedule] }

        // Mass of the Holy Spirit / back-to-school early dismissal day — falls
        // back to last year's known sequence until CalendarWiz posts a real
        // table for the new year. Narrow match (exact known title + release
        // time) so a genuinely different early-dismissal day later in the year
        // doesn't get this specific sequence by accident. Only reached once a
        // real parse above has already failed, so a posted table always wins.
        let titleLower = event.title.lowercased()
        if titleLower.contains("early dismissal") && titleLower.contains("11:15") {
            return [massOfHolySpiritSchedule(on: event.startDate, graduationYear: graduationYear)]
        }

        return []
    }

    private func parseSingle(from event: SchoolEvent) -> BellSchedule? {
        guard let text = event.description, !text.isEmpty else { return nil }
        let lines = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard let headerIndex = lines.firstIndex(where: { $0.lowercased() == "period" }) else {
            // Not the stacked table — try one row per line instead.
            return parseInline(lines: lines, event: event)
        }

        let metaLines = Array(lines[..<headerIndex])
        let scheduleType = inferScheduleType(from: metaLines + [event.title])

        let afterHeader = Array(lines[(headerIndex + 1)...])

        var dataStart = 0
        let columnHeaders = ["begin", "end", "total", "min", "minutes"]
        while dataStart < afterHeader.count &&
              columnHeaders.contains(afterHeader[dataStart].lowercased()) {
            dataStart += 1
        }

        let dataLines = Array(afterHeader[dataStart...])

        // A row is a name followed by two times. Some tables add a minutes
        // total after that and some don't — Nov 2 2026's liturgy schedule had
        // a blank fourth column, which arrives as nothing — so rows are found
        // by that shape rather than counted off in fours. Counting in fours
        // slid the rows out of step and kept only Periods 0, 3 and 5. A total
        // ("50") is never followed by a time, so it's stepped over, never
        // read as the next row's period number.
        var periods: [Period] = []
        var i = 0
        while i + 2 < dataLines.count {
            let name = dataLines[i]
            guard !columnHeaders.contains(name.lowercased()),
                  parseTime(name) == nil,
                  let startComps = parseTime(dataLines[i + 1]),
                  let endComps   = parseTime(dataLines[i + 2])
            else { i += 1; continue }

            periods.append(Period(
                id: "\(event.id)-\(periods.count)",
                name: normalizeName(name),
                startTime: startComps,
                endTime: endComps
            ))
            i += 3
        }

        periods = Self.namingMissingLunch(Self.clippingOverlaps(periods))
        guard !periods.isEmpty else { return nil }

        return BellSchedule(
            id: event.id,
            date: event.startDate,
            scheduleType: scheduleType,
            periods: periods,
            sourceEventID: event.id
        )
    }

    // MARK: - One Row Per Line

    /// The other layout CalendarWiz schedules arrive in: every row on one
    /// line, times first, dotted leader, then the name —
    ///
    ///     8:00 &mdash; 8:40.................... First Period
    ///     11:50 &mdash; 12:25......................... Lunch
    ///
    /// First seen on the Oct 2, 2026 Homecoming Rally schedule, which the
    /// stacked-table parser above found nothing in, so the day showed no bells
    /// at all. The dash arrives as a literal HTML entity in the plain-text
    /// DESCRIPTION, so entities are decoded here before matching. The name can
    /// also come first ("First Period ..... 8:00 - 8:40"); both orders work.
    ///
    /// Lines with a single time ("7:55 ..... First Bell") are skipped on
    /// purpose — a bell is a moment, not a block. Fewer than three rows is not
    /// treated as a schedule, so a description that merely mentions a time
    /// range ("Dance 7:00 - 10:00") isn't mistaken for one.
    private func parseInline(lines: [String], event: SchoolEvent) -> BellSchedule? {
        let time = #"(\d{1,2}:\d{2}\s*(?:[AaPp]\.?[Mm]\.?)?)"#
        let dash = #"\s*(?:-|–|—|to)\s*"#
        let leader = #"[\s.·…_]*"#
        let timesFirst = try? NSRegularExpression(pattern: "^" + time + dash + time + leader + #"(.+?)\s*$"#)
        let nameFirst  = try? NSRegularExpression(pattern: #"^(.+?)"# + leader + time + dash + time + #"\s*$"#)

        var periods: [Period] = []
        for rawLine in lines {
            let line = Self.decodeEntities(rawLine)
            let range = NSRange(line.startIndex..., in: line)

            var name: String?, startStr: String?, endStr: String?
            if let m = timesFirst?.firstMatch(in: line, range: range), m.numberOfRanges == 4 {
                startStr = Self.group(m, 1, in: line)
                endStr   = Self.group(m, 2, in: line)
                name     = Self.group(m, 3, in: line)
            } else if let m = nameFirst?.firstMatch(in: line, range: range), m.numberOfRanges == 4 {
                name     = Self.group(m, 1, in: line)
                startStr = Self.group(m, 2, in: line)
                endStr   = Self.group(m, 3, in: line)
            }

            guard let name = name?.trimmingCharacters(in: CharacterSet(charactersIn: " .·…_-")),
                  !name.isEmpty,
                  let startStr, let endStr,
                  let start = parseTime(startStr.replacingOccurrences(of: ".", with: "")),
                  let end   = parseTime(endStr.replacingOccurrences(of: ".", with: ""))
            else { continue }

            periods.append(Period(
                id: "\(event.id)-\(periods.count)",
                name: normalizeName(Self.periodName(fromOrdinal: name)),
                startTime: start,
                endTime: end
            ))
        }

        guard periods.count >= 3 else { return nil }
        periods = Self.namingMissingLunch(Self.clippingOverlaps(periods))

        return BellSchedule(
            id: event.id,
            date: event.startDate,
            scheduleType: inferScheduleType(from: lines + [event.title]),
            periods: periods,
            sourceEventID: event.id
        )
    }

    /// Rows in time order, with any row that runs into the next one cut off
    /// where the next one starts. A schedule can't have two things at once —
    /// the header, the Live Activity and the bells sent to the worker all
    /// assume one slot at a time — and an overlap is a typo on the posting:
    /// Nov 2 2026 listed "Mass 12:15–1:45" across Periods 5 and 6.
    static func clippingOverlaps(_ periods: [Period]) -> [Period] {
        func minutes(_ c: DateComponents) -> Int { (c.hour ?? 0) * 60 + (c.minute ?? 0) }
        let sorted = periods.enumerated().sorted {
            (minutes($0.element.startTime), $0.offset) < (minutes($1.element.startTime), $1.offset)
        }.map(\.element)
        return sorted.enumerated().compactMap { i, p in
            guard i + 1 < sorted.count, minutes(p.endTime) > minutes(sorted[i + 1].startTime) else { return p }
            let next = sorted[i + 1].startTime
            // Starts no earlier than the next row: nothing left of it.
            guard minutes(next) > minutes(p.startTime) else { return nil }
            return Period(id: p.id, name: p.name, startTime: p.startTime, endTime: next)
        }
    }

    /// Every school day has a lunch. When the posting has no Lunch row but
    /// lists the liturgy twice in a row ("Liturgy 11:10–12:15", then "Mass
    /// 12:15–1:45" on Nov 2 2026 — the same service, and the second one sits
    /// where lunch goes), the second is the lunch, mislabeled. Only that
    /// case: a day that posts its Lunch, or one Mass, is left as posted.
    static func namingMissingLunch(_ periods: [Period]) -> [Period] {
        guard !periods.contains(where: { $0.name.lowercased().contains("lunch") }) else { return periods }
        func isService(_ p: Period) -> Bool {
            let n = p.name.lowercased()
            return n.contains("mass") || n.contains("liturgy")
        }
        var out = periods
        if let i = out.indices.dropFirst().first(where: { isService(out[$0]) && isService(out[$0 - 1]) }) {
            let p = out[i]
            out[i] = Period(id: p.id, name: "Lunch", startTime: p.startTime, endTime: p.endTime)
        }
        return out
    }

    /// "First Period" / "1st Period" / "Period 1" → "Period 1", so the block
    /// picks up the student's own class name and colour. ScheduleEngine only
    /// recognises the "Period N" form. Anything else is returned unchanged.
    private static func periodName(fromOrdinal raw: String) -> String {
        let words = ["zero": 0, "first": 1, "second": 2, "third": 3, "fourth": 4,
                     "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8]
        let lower = raw.lowercased().trimmingCharacters(in: .whitespaces)

        if lower.hasSuffix(" period") {
            let lead = String(lower.dropLast(" period".count)).trimmingCharacters(in: .whitespaces)
            if let n = words[lead] { return "Period \(n)" }
            let digits = lead.prefix(while: \.isNumber)
            if !digits.isEmpty, let n = Int(digits) { return "Period \(n)" }
        }
        if lower.hasPrefix("period "), let n = Int(lower.dropFirst("period ".count)) {
            return "Period \(n)"
        }
        return raw
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&mdash;", with: "—")
         .replacingOccurrences(of: "&ndash;", with: "–")
         .replacingOccurrences(of: "&nbsp;", with: " ")
         .replacingOccurrences(of: "&amp;", with: "&")
         .trimmingCharacters(in: .whitespaces)
    }

    private static func group(_ m: NSTextCheckingResult, _ i: Int, in s: String) -> String? {
        Range(m.range(at: i), in: s).map { String(s[$0]) }
    }

    // MARK: - Time Parsing

    private func parseTime(_ raw: String) -> DateComponents? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        var isPM: Bool? = nil
        if s.uppercased().hasSuffix("AM") { isPM = false; s = String(s.dropLast(2)) }
        if s.uppercased().hasSuffix("PM") { isPM = true;  s = String(s.dropLast(2)) }

        let parts = s.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        var hour = parts[0], minute = parts[1]

        if let pm = isPM {
            if pm  && hour < 12 { hour += 12 }
            if !pm && hour == 12 { hour = 0 }
        } else {
            if hour < 6 { hour += 12 }
        }

        var comps = DateComponents()
        comps.hour = hour
        comps.minute = minute
        return comps
    }

    // MARK: - Helpers

    private func inferScheduleType(from lines: [String]) -> ScheduleType {
        let combined = lines.joined(separator: " ").lowercased()
        let hasLiturgy     = combined.contains("liturgy") || combined.contains("mass")
        let hasOdd         = combined.contains("odd")
        let hasEven        = combined.contains("even")
        let hasBlock       = combined.contains("block")
        let hasEarlyRel    = combined.contains("early release") || combined.contains("early dismissal")

        if combined.contains("final exam") || combined.contains("finals") { return .finals }
        if hasEarlyRel && hasLiturgy  { return .earlyReleaseLiturgy }
        if hasEarlyRel                { return .earlyRelease }
        if combined.contains("extended lunch") { return .extendedLunch }   // see BellScheduleDetector
        if hasOdd  && hasBlock && hasLiturgy { return .oddBlockLiturgy }
        if hasEven && hasBlock && hasLiturgy { return .evenBlockLiturgy }
        if hasOdd  && hasBlock               { return .oddBlock }
        if hasEven && hasBlock               { return .evenBlock }
        // After the block checks — see BellScheduleDetector.scheduleType: the
        // weekly "Late Start/ADVISING/Even Block" Thursday is an Even Block day.
        if combined.contains("late start")                                 { return .lateStart }
        if combined.contains("assembly") || combined.contains("rally") { return .assembly }
        if combined.contains("special")      { return .special }
        if combined.contains("regular") && hasLiturgy { return .regularLiturgy }
        if combined.contains("regular")      { return .regular }
        if hasLiturgy                        { return .regularLiturgy }
        return .unknown
    }

    // MARK: - Senior Presentation Schedule Factory

    private func seniorPresentationSchedule(
        on date: Date,
        graduationYear: Int?
    ) -> BellSchedule? {
        guard let graduationYear else { return nil }
        let dayKey   = DateFormatter.isoDay.string(from: date)
        let isSenior = PathwaysService.schoolYear(for: date) + 1 == graduationYear

        func t(_ h: Int, _ m: Int) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; return c
        }

        let periods: [Period]
        if isSenior {
            periods = [
                Period(id: "\(dayKey)-sp-5f",   name: "Period 5 Final",      startTime: t(8,5),   endTime: t(9,30)),
                Period(id: "\(dayKey)-sp-brk",  name: "Break",               startTime: t(9,30),  endTime: t(9,40)),
                Period(id: "\(dayKey)-sp-6f",   name: "Period 6 Final",      startTime: t(9,45),  endTime: t(11,10)),
                Period(id: "\(dayKey)-sp-pres", name: "Senior Presentation",  startTime: t(11,15), endTime: t(12,10)),
            ]
        } else {
            periods = [
                Period(id: "\(dayKey)-sp-1",    name: "Period 1",            startTime: t(8,5),   endTime: t(8,45)),
                Period(id: "\(dayKey)-sp-2",    name: "Period 2",            startTime: t(8,50),  endTime: t(9,30)),
                Period(id: "\(dayKey)-sp-brk",  name: "Break",               startTime: t(9,30),  endTime: t(9,40)),
                Period(id: "\(dayKey)-sp-3",    name: "Period 3",            startTime: t(9,45),  endTime: t(10,25)),
                Period(id: "\(dayKey)-sp-4",    name: "Period 4",            startTime: t(10,30), endTime: t(11,10)),
                Period(id: "\(dayKey)-sp-pres", name: "Senior Presentation",  startTime: t(11,15), endTime: t(12,10)),
                Period(id: "\(dayKey)-sp-lnch", name: "Lunch",               startTime: t(12,10), endTime: t(12,40)),
                Period(id: "\(dayKey)-sp-5",    name: "Period 5",            startTime: t(12,45), endTime: t(13,25)),
                Period(id: "\(dayKey)-sp-6",    name: "Period 6",            startTime: t(13,30), endTime: t(14,10)),
                Period(id: "\(dayKey)-sp-7",    name: "Period 7",            startTime: t(14,20), endTime: t(15,0)),
            ]
        }

        return BellSchedule(
            id: "seniorp-\(dayKey)-\(isSenior ? "senior" : "assembly")",
            date: date,
            scheduleType: .seniorPresentation,
            periods: periods,
            sourceEventID: "senior-presentation"
        )
    }

    private func normalizeName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "break":    return "Break"
        case "lunch":    return "Lunch"
        case "advisory": return "Advisory"
        case "passing":  return "Passing"
        default:
            if let _ = Int(raw) { return "Period \(raw)" }
            return raw.capitalized
        }
    }

    // MARK: - Mass of the Holy Spirit Schedule Factory
    //
    // Annual back-to-school day: attendance, class meetings + photos (order
    // swapped by grade group), then Mass together, released 11:15 AM. Grade-
    // aware the same way seniorPresentationSchedule is above — juniors/seniors
    // and freshmen/sophomores do the two blocks in opposite order. Falls back
    // to a neutral combined label for both blocks if grade can't be resolved,
    // rather than guessing which group the student is actually in.

    private func massOfHolySpiritSchedule(on date: Date, graduationYear: Int?) -> BellSchedule {
        let dayKey = DateFormatter.isoDay.string(from: date)
        let grade  = graduationYear.flatMap { PathwaysService.gradeLevel(graduationYear: $0, on: date) }

        func t(_ h: Int, _ m: Int) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; return c
        }

        let firstBlockName: String
        let secondBlockName: String
        if let grade, grade >= 11 {
            firstBlockName  = "Class Meeting"
            secondBlockName = "Photos"
        } else if let grade, grade <= 10 {
            firstBlockName  = "Photos"
            secondBlockName = "Class Meeting"
        } else {
            firstBlockName  = "Class Meeting / Photos"
            secondBlockName = "Class Meeting / Photos"
        }

        let periods = [
            Period(id: "\(dayKey)-mhs-1",    name: "Period 1",                startTime: t(8,0),  endTime: t(8,5)),
            Period(id: "\(dayKey)-mhs-b1",   name: firstBlockName,            startTime: t(8,5),  endTime: t(9,5)),
            Period(id: "\(dayKey)-mhs-pass", name: "Passing",                 startTime: t(9,5),  endTime: t(9,10)),
            Period(id: "\(dayKey)-mhs-b2",   name: secondBlockName,           startTime: t(9,10), endTime: t(10,10)),
            Period(id: "\(dayKey)-mhs-mass", name: "Mass of the Holy Spirit", startTime: t(10,10), endTime: t(11,15)),
        ]

        return BellSchedule(
            id: "mass-holy-spirit-\(dayKey)",
            date: date,
            scheduleType: .earlyRelease,
            periods: periods,
            sourceEventID: "floor-last-year"
        )
    }
}
