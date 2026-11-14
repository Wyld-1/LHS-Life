//
//  SportsStore.swift
//  LHS Life
//
//  The Sports tab's data: the athletics site's schedule (AthleticsService),
//  cached on disk and refreshed every six hours at most, plus student
//  section themes, matched from the school calendar.
//
//  Nothing is fetched until the Sports tab is opened.
//

import Foundation
import Observation

@MainActor
@Observable
final class SportsStore {

    static let shared = SportsStore()

    private(set) var snapshot: AthleticsSnapshot?
    private(set) var isLoading = false
    /// True when there's nothing to show because the site couldn't be read.
    private(set) var failed = false
    /// A game another tab asked the Sports tab to open (tapped in Events).
    var pendingGameID: String?

    private let service = AthleticsService()
    private static let staleAfter: TimeInterval = 6 * 60 * 60

    private static let cacheURL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("lasalle_athletics.json")

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL) {
            snapshot = try? JSONDecoder().decode(AthleticsSnapshot.self, from: data)
        }
    }

    var isStale: Bool {
        guard let snapshot else { return true }
        return Date().timeIntervalSince(snapshot.fetched) > Self.staleAfter
    }

    func loadIfNeeded() async {
        if isStale { await refresh() }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            // Robotics comes from FTC Scout, separately: if it fails, keep
            // the robotics already showing.
            async let robotics = try? RoboticsService().fetch()
            var fresh = try await service.fetch()
            if let season = await robotics {
                fresh.robotics = season.games
                fresh.roboticsStanding = season.standing
            } else {
                fresh.robotics = snapshot?.robotics
                fresh.roboticsStanding = snapshot?.roboticsStanding
            }
            snapshot = fresh
            failed = false
            if let data = try? JSONEncoder().encode(fresh) {
                try? data.write(to: Self.cacheURL, options: .atomic)
            }
        } catch {
            // Keep showing the cached schedule; only an empty tab is a failure.
            failed = snapshot == nil
        }
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: Self.cacheURL)
        snapshot = nil
    }

    // MARK: - Queries

    /// The athletics site's games plus the robotics team's competitions.
    var games: [AthleticsGame] { (snapshot?.games ?? []) + (snapshot?.robotics ?? []) }
    var roboticsStanding: RoboticsStanding? { snapshot?.roboticsStanding }

    /// Sports with anything on the schedule, busiest first.
    var sports: [String] {
        let counts = Dictionary(grouping: games, by: \.sport).mapValues(\.count)
        return counts.keys.sorted { (counts[$0] ?? 0, $1) > (counts[$1] ?? 0, $0) }
    }
}

// MARK: - Student section themes

/// What the student section wears, from a school calendar entry like
/// "Football Dress Up Theme: Denim Domination".
nonisolated struct GameTheme: Hashable {
    let name: String
    let detail: String?
}

nonisolated enum GameThemeFinder {

    static let sportWords = [
        "football", "basketball", "volleyball", "soccer", "baseball", "softball",
        "tennis", "golf", "track", "cross country", "wrestling", "swim"
    ]

    /// The theme posted for this game's day. One that names a sport only
    /// matches that sport; one that names none matches any game that day.
    /// Spirit week days are themes for school, not for a game.
    static func theme(for game: AthleticsGame, in events: [SchoolEvent]) -> GameTheme? {
        let cal = Calendar.current
        for event in events where cal.isDate(event.startDate, inSameDayAs: game.start) {
            let title = event.title.lowercased()
            guard title.contains("theme"), !title.contains("spirit week") else { continue }
            let named = sportWords.filter { title.contains($0) }
            guard named.isEmpty || named.contains(where: { game.sport.lowercased().contains($0) }) else { continue }
            return GameTheme(name: name(from: event.title), detail: detail(from: event.description))
        }
        return nil
    }

    /// "Football Dress up theme: "Wiggin Out"/Pink out" → Wiggin Out / Pink Out
    static func name(from title: String) -> String {
        guard let range = title.range(of: "theme", options: .caseInsensitive) else { return title }
        let quotes = CharacterSet(charactersIn: "\"“”'‘’")
        let rest = title[range.upperBound...]
            .trimmingCharacters(in: CharacterSet(charactersIn: ":-–— ").union(.whitespaces))
            .components(separatedBy: "/")
            .map { $0.trimmingCharacters(in: quotes.union(.whitespaces)) }
            .filter { !$0.isEmpty }
            .joined(separator: " / ")
        return rest.isEmpty ? title : rest
    }

    /// The first paragraph of the entry's description, if it says anything.
    static func detail(from description: String?) -> String? {
        guard let first = description.map(decodeEntities)?
            .components(separatedBy: "\n\n").first?
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines),
              first.count > 3 else { return nil }
        return first.count > 400 ? String(first.prefix(397)) + "…" : first
    }

    /// CalendarWiz descriptions keep HTML entities ("&mdash;") in plain text.
    static func decodeEntities(_ text: String) -> String {
        let named = [
            "&mdash;": "—", "&ndash;": "–", "&amp;": "&", "&nbsp;": " ", "&quot;": "\"",
            "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&hellip;": "…",
            "&apos;": "'", "&lt;": "<", "&gt;": ">"
        ]
        var out = text
        for (entity, char) in named { out = out.replacingOccurrences(of: entity, with: char) }
        // Numeric ones: &#39; and &#x2014;
        guard let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);") else { return out }
        let ns = out as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let hex = ns.substring(with: match.range(at: 1)) == "x"
            let digits = ns.substring(with: match.range(at: 2))
            if let code = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                result.append(Character(scalar))
            } else {
                result += ns.substring(with: match.range)
            }
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}

// MARK: - Games on the school calendar

/// Links a school calendar entry like "Girls Soccer at Cle Elum 6PM" to the
/// athletics site's game, so tapping it in Events opens the game's details.
nonisolated enum GameEventMatcher {

    /// Words in a school name too common to tell schools apart.
    private static let commonWords: Set<String> = [
        "high", "school", "prep", "christian", "valley", "east", "west", "north", "south", "academy"
    ]

    /// Cheap check before the schedule is loaded: names a sport, and isn't
    /// a dress-up theme, a camp or a cheer competition.
    static func mightBeGame(_ event: SchoolEvent) -> Bool {
        let title = event.title.lowercased()
        guard !["theme", "camp", "cheer"].contains(where: title.contains) else { return false }
        return GameThemeFinder.sportWords.contains(where: title.contains)
    }

    /// The game this entry is about: same day and sport, preferring the one
    /// whose opponent it names, then varsity. A title naming one
    /// gender only matches that gender's games.
    static func game(for event: SchoolEvent, in games: [AthleticsGame]) -> AthleticsGame? {
        guard mightBeGame(event) else { return nil }
        let title = event.title.lowercased()
        let cal = Calendar.current
        let girls = title.contains("girls"), boys = title.contains("boys")
        // "Girls Basketball at Reardan" is never the boys' game that day.
        let onlyGender: String? = girls == boys ? nil : (girls ? "girls" : "boys")
        let candidates = games.filter {
            cal.isDate($0.start, inSameDayAs: event.startDate)
                && title.contains($0.sport.lowercased())
                && (onlyGender == nil || $0.gender == nil || $0.gender?.lowercased() == onlyGender)
        }
        func score(_ game: AthleticsGame) -> Int {
            var points = 0
            let words = AthleticsGame.shortName(game.opponent?.name ?? "")
                .lowercased()
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { $0.count >= 4 && !commonWords.contains($0) }
            if words.contains(where: title.contains) { points += 4 }
            if game.level?.lowercased() == "varsity" { points += 1 }
            return points
        }
        return candidates
            .sorted { $0.start < $1.start }
            .max { score($0) < score($1) }
    }
}

// MARK: - Sports only on the school calendar

/// Athletics entries on the school calendar that the athletics site doesn't
/// list (cross country meets, wrestling, cheer, playoffs, tournaments),
/// turned into games so the Sports tab shows them too. They have no logo,
/// colors or score: just the sport, the day, a time when the title gives
/// one, and where.
nonisolated enum CalendarGames {

    /// Checked in order: "cross country" before "country", "basketball" before "ball".
    private static let sports: [(word: String, name: String)] = [
        ("cross country", "Cross Country"), ("wrestling", "Wrestling"), ("cheer", "Cheer"),
        ("basketball", "Basketball"), ("volleyball", "Volleyball"), ("football", "Football"),
        ("soccer", "Soccer"), ("baseball", "Baseball"), ("softball", "Softball"),
        ("tennis", "Tennis"), ("golf", "Golf"), ("track", "Track"), ("swim", "Swimming")
    ]

    /// Every athletics entry the site's schedule doesn't already cover.
    static func extras(from events: [SchoolEvent], beside games: [AthleticsGame]) -> [AthleticsGame] {
        var seen = Set<String>()
        return events.compactMap { event in
            guard GameEventMatcher.game(for: event, in: games) == nil else { return nil }
            // The calendar sometimes posts the same entry twice.
            let key = "\(event.title.lowercased())|\(Calendar.current.startOfDay(for: event.startDate).timeIntervalSince1970)"
            guard seen.insert(key).inserted else { return nil }
            return game(from: event)
        }
    }

    /// A game made from one calendar entry, or nil if it isn't a sporting event.
    static func game(from event: SchoolEvent) -> AthleticsGame? {
        guard event.category == .athletics else { return nil }
        let lower = event.title.lowercased()
        guard !lower.contains("camp"), let sport = sports.first(where: { lower.contains($0.word) }) else { return nil }

        let cal = Calendar.current
        let day = cal.startOfDay(for: event.startDate)
        let clock = event.isAllDay ? clockTime(in: event.title) : nil
        let start: Date
        if !event.isAllDay {
            start = event.startDate
        } else if let clock {
            start = cal.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day) ?? day
        } else {
            // Late in the day, so it stays "upcoming" until the day is over.
            start = day.addingTimeInterval(22 * 60 * 60)
        }

        let cleaned = title(from: event.title, sportWord: sport.word)
        let girls = lower.contains("girls"), boys = lower.contains("boys") || lower.contains("b/g")
        let gender: String? = girls && boys ? nil : girls ? "Girls" : boys ? "Boys" : nil
        let both = (girls && boys) || lower.contains("b/g")
        let team = both ? "Boys & Girls \(sport.name)" : [gender, sport.name].compactMap { $0 }.joined(separator: " ")

        return AthleticsGame(
            id: "cal-\(event.id)",
            start: start,
            sport: sport.name,
            teamName: team,
            level: nil,
            gender: both ? nil : gender,
            title: cleaned,
            isHome: ["at la salle", "la salle hosting", "@ home", "hosting"].contains(where: lower.contains),
            opponent: opponent(in: cleaned, sport: sport.name, eventID: event.id),
            venue: event.location.flatMap { $0.isEmpty ? nil : $0 },
            city: nil,
            isCancelled: lower.contains("cancel"),
            isPostponed: lower.contains("postpone"),
            ourScore: nil,
            theirScore: nil,
            streamURL: nil,
            replayURL: nil,
            timeTBD: event.isAllDay && clock == nil ? true : nil,
            calendarEventID: event.id
        )
    }

    /// Team sports played against one school: "at East Valley" and "vs
    /// Highland" name an opponent. Meets, tournaments and championships
    /// don't, and stay competitions.
    private static let headToHead: Set<String> = [
        "Basketball", "Volleyball", "Football", "Soccer", "Baseball", "Softball", "Tennis"
    ]

    /// "vs Colfax at West Valley (Spokane)" → Colfax; "at Reardan Tournament" → nil.
    static func opponent(in title: String, sport: String, eventID: String) -> AthleticsSchool? {
        guard headToHead.contains(sport) else { return nil }
        let lead = ["at ", "vs "].first { title.hasPrefix($0) }
        guard let lead else { return nil }
        var name = String(title.dropFirst(lead.count))
        for stop in [" at ", " @ ", " (", " - "] {
            if let r = name.range(of: stop, options: .caseInsensitive) { name = String(name[..<r.lowerBound]) }
        }
        name = name.trimmingCharacters(in: .whitespaces)
        let lower = name.lowercased()
        let events = ["tournament", "invitational", "championship", "classic", "jamboree", "tbd", "tba"]
        guard name.count >= 3, !events.contains(where: lower.contains) else { return nil }
        return AthleticsSchool(id: "cal-opponent-\(eventID)", name: name, mascot: nil, colorHex: nil, logoURL: nil)
    }

    /// The first clock time in a title: "7:30 PM", "6PM", "4pm".
    static func clockTime(in title: String) -> (hour: Int, minute: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,2})(?::(\d{2}))?\s*([AaPp])\.?[Mm]\b"#),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let h = Range(match.range(at: 1), in: title).flatMap({ Int(title[$0]) }),
              let ap = Range(match.range(at: 3), in: title).map({ title[$0].lowercased() })
        else { return nil }
        let m = Range(match.range(at: 2), in: title).flatMap { Int(title[$0]) } ?? 0
        guard (1...12).contains(h), (0..<60).contains(m) else { return nil }
        return ((h % 12) + (ap == "p" ? 12 : 0), m)
    }

    /// "Girls Soccer at Cle Elum 6PM" → "at Cle Elum";
    /// "Volleyball with Highland at La Salle, JV at 5 PM…" → "vs Highland".
    static func title(from raw: String, sportWord: String) -> String {
        var t = raw
        // Team-by-team times come after a comma; the card has room for one line.
        if let comma = t.firstIndex(of: ",") { t = String(t[..<comma]) }
        t = t.replacingOccurrences(of: #"(?i)\s*\bTimes?\s+(TBD|\d{1,2}(:\d{2})?\s*[ap]\.?m\.?)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)\s*\b\d{1,2}(:\d{2})?\s*[ap]\.?m\.?(\s+start)?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        // Lead with "at"/"vs" like the site's games, when the title allows it.
        if let range = t.lowercased().range(of: sportWord) {
            let rest = t[range.upperBound...].trimmingCharacters(in: .whitespaces)
            let lowerRest = rest.lowercased()
            for (prefix, lead) in [("at ", "at "), ("vs. ", "vs "), ("vs ", "vs "), ("vrs ", "vs "), ("with ", "vs ")]
            where lowerRest.hasPrefix(prefix) {
                var out = lead + rest.dropFirst(prefix.count)
                if lead == "vs ", let home = out.range(of: " at La Salle", options: .caseInsensitive) {
                    out.removeSubrange(home)
                }
                return out
            }
        }
        return t
    }
}
