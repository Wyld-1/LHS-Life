//
//  AthleticsService.swift
//  LHS Life
//
//  Reads the school's athletics site (lasallelightningathletics.com, run by
//  PlayOn). Only the public pages any visitor gets, as HTML: never the site's
//  private API, whose key is in its scripts but isn't ours to use.
//
//  The pages are Next.js, and each one carries its data as a "flight"
//  payload: JSON split across `self.__next_f.push([1,"…"])` script tags. We
//  join those strings and pull the arrays we need out by key.
//
//  What the pages give us:
//    /schedule?year=…   the next 10 games school-wide, the season's first 10
//                       past ones, and every team (in the Sports menu)
//    /                  the latest result, the only score in any page
//    /sport/…?team=…    up to 10 past and 10 upcoming games for one team
//
//  Traps, each handled below:
//    • Start times end in "Z" but are local wall-clock time. The site prints
//      18:30Z as 6:30 PM, so we read the clock time literally, in Pacific.
//    • A list's later events refer to the first one's team as a string
//      ("$54:props:…") rather than repeating it. On a team page we already
//      know the team.
//    • Schools can be missing (an opponent still TBA).
//    • Live streams aren't on the "Live Stream" link (Team1, now defunct):
//      each game carries its own NFHS Network link, category 2 live and
//      category 3 replay.
//
//  If PlayOn changes their site, this is the file that breaks. Keeping all of
//  it here means it could move to the Worker as-is.
//

import Foundation

// MARK: - Models

nonisolated struct AthleticsSchool: Codable, Hashable {
    let id: String?
    let name: String
    let mascot: String?
    let colorHex: String?
    let logoURL: URL?
}

nonisolated struct AthleticsTeam: Codable, Hashable, Identifiable {
    let id: String
    let displayName: String
    let sport: String
    let gender: String?
    let level: String?
    let season: String?
    let hidesGender: Bool
}

nonisolated struct AthleticsGame: Codable, Hashable, Identifiable {
    let id: String
    let start: Date
    let sport: String
    /// "Boys Varsity Basketball", as the site names the team.
    let teamName: String
    let level: String?
    let gender: String?
    /// For meets and activities, which have a name instead of an opponent.
    let title: String?
    let isHome: Bool
    let opponent: AthleticsSchool?
    let venue: String?
    let city: String?
    let isCancelled: Bool
    let isPostponed: Bool
    var ourScore: Int?
    var theirScore: Int?
    let streamURL: URL?
    let replayURL: URL?
    /// The school calendar posted the day but no time (all-day entries).
    var timeTBD: Bool? = nil
    /// Set on games made from a school calendar entry (CalendarGames).
    var calendarEventID: String? = nil

    // Robotics competitions (RoboticsService): a day-long event with a place
    // instead of a score.
    /// Runs all day: shown as "All day", not a start time.
    var allDay: Bool? = nil
    /// The team's qualification rank, and how many teams were ranked.
    var rank: Int? = nil
    var fieldSize: Int? = nil
    /// "4–2", or "4–2–1" with ties.
    var record: String? = nil
    /// "Inspire Award, 2nd place". Team awards only: no student names.
    var awards: [String]? = nil
    /// Where the full results live.
    var resultsURL: URL? = nil

    var hasScore: Bool { ourScore != nil && theirScore != nil }
}

nonisolated struct AthleticsSnapshot: Codable {
    let games: [AthleticsGame]
    let teams: [AthleticsTeam]
    let fetched: Date
    /// The robotics team's competitions, from FTC Scout (RoboticsService).
    var robotics: [AthleticsGame]? = nil
    /// Where the robotics team ranks in Washington this season.
    var roboticsStanding: RoboticsStanding? = nil
}

// MARK: - Service

nonisolated struct AthleticsService: Sendable {

    static let base = URL(string: "https://www.lasallelightningathletics.com")!

    /// The whole picture: school schedule, latest result, and the varsity
    /// teams in this season and the last, for their fuller schedules.
    func fetch(now: Date = Date()) async throws -> AthleticsSnapshot {
        let year = Self.schoolYear(for: now)
        async let scheduleHTML = page("/schedule?year=\(year)")
        async let homeHTML     = page("/")

        let schedule = AthleticsParser.payload(fromHTML: try await scheduleHTML)
        var teams = AthleticsParser.teams(in: schedule)
        var games = AthleticsParser.events(in: schedule, pageTeam: nil)

        // The home page is big, and it's only here for its result. Losing it
        // costs a score, not the tab.
        if let home = try? await homeHTML {
            let payload = AthleticsParser.payload(fromHTML: home)
            if teams.isEmpty { teams = AthleticsParser.teams(in: payload) }
            games += AthleticsParser.results(in: payload)
        }

        let seasons = Self.seasons(around: now)
        let wanted = teams.filter { $0.level == "Varsity" && seasons.contains($0.season ?? "") }
        let teamGames = await withTaskGroup(of: [AthleticsGame].self) { group in
            for team in wanted {
                group.addTask { [self] in
                    guard let html = try? await self.page(Self.teamPath(team, year: year)) else { return [] }
                    return AthleticsParser.events(in: AthleticsParser.payload(fromHTML: html), pageTeam: team)
                }
            }
            var all: [AthleticsGame] = []
            for await batch in group { all += batch }
            return all
        }
        games += teamGames

        return AthleticsSnapshot(games: Self.merge(games), teams: teams, fetched: now)
    }

    private func page(_ path: String) async throws -> String {
        guard let url = URL(string: path, relativeTo: Self.base) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
        return html
    }

    /// The same game can arrive from the school schedule, a team page and the
    /// results. Keep one, with whatever score any copy had.
    private static func merge(_ games: [AthleticsGame]) -> [AthleticsGame] {
        var byID: [String: AthleticsGame] = [:]
        for game in games {
            guard var kept = byID[game.id] else { byID[game.id] = game; continue }
            if !kept.hasScore && game.hasScore {
                kept.ourScore = game.ourScore
                kept.theirScore = game.theirScore
            }
            byID[game.id] = kept
        }
        return byID.values.sorted { $0.start < $1.start }
    }

    // MARK: Paths and seasons

    /// "2026-2027": school years turn over in August.
    static func schoolYear(for date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let year = cal.component(.year, from: date)
        let start = cal.component(.month, from: date) >= 8 ? year : year - 1
        return "\(start)-\(start + 1)"
    }

    /// This season and the one before, for its results.
    static func seasons(around date: Date) -> Set<String> {
        switch Calendar(identifier: .gregorian).component(.month, from: date) {
        case 11, 12, 1, 2: return ["Winter", "Fall"]
        case 3...6:        return ["Spring", "Winter"]
        default:           return ["Fall", "Spring"]
        }
    }

    static func teamPath(_ team: AthleticsTeam, year: String) -> String {
        let sport = team.sport.lowercased().replacingOccurrences(of: " ", with: "-")
        let slug = team.hidesGender ? sport : "\((team.gender ?? "").lowercased())-\(sport)"
        return "/sport/\(slug)/schedule?team=\(team.id)&year=\(year)"
    }
}

// MARK: - Parser

nonisolated enum AthleticsParser {

    static let laSalleID = "14919"

    /// The page's flight payload, its script-tag strings decoded and joined.
    static func payload(fromHTML html: String) -> [UInt8] {
        let pattern = #"self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        var joined = ""
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            // Each piece is a JSON string literal without its quotes.
            if let data = "\"\(raw)\"".data(using: .utf8),
               let piece = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String {
                joined += piece
            }
        }
        return Array(joined.utf8)
    }

    // MARK: Pulling values out by key

    private static func index(of needle: String, in bytes: [UInt8], from start: Int = 0) -> Int? {
        let n = Array(needle.utf8)
        guard !n.isEmpty, bytes.count >= n.count, start <= bytes.count - n.count else { return nil }
        var i = start
        let last = bytes.count - n.count
        while i <= last {
            if bytes[i] == n[0] {
                var j = 1
                while j < n.count && bytes[i + j] == n[j] { j += 1 }
                if j == n.count { return i }
            }
            i += 1
        }
        return nil
    }

    /// The JSON array or object starting at `start`, read by bracket matching.
    private static func json(at start: Int, in bytes: [UInt8]) -> Any? {
        guard start < bytes.count, bytes[start] == UInt8(ascii: "[") || bytes[start] == UInt8(ascii: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        var i = start
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                if escaped { escaped = false }
                else if b == UInt8(ascii: "\\") { escaped = true }
                else if b == UInt8(ascii: "\"") { inString = false }
            } else if b == UInt8(ascii: "\"") {
                inString = true
            } else if b == UInt8(ascii: "[") || b == UInt8(ascii: "{") {
                depth += 1
            } else if b == UInt8(ascii: "]") || b == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 {
                    return try? JSONSerialization.jsonObject(with: Data(bytes[start...i]))
                }
            }
            i += 1
        }
        return nil
    }

    private static func array(forKey key: String, in bytes: [UInt8]) -> [[String: Any]] {
        let needle = "\"\(key)\":"
        guard let at = index(of: needle, in: bytes) else { return [] }
        return (json(at: at + needle.utf8.count, in: bytes) as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    // MARK: Teams

    static func teams(in bytes: [UInt8]) -> [AthleticsTeam] {
        var found: [String: AthleticsTeam] = [:]
        let needle = "\"teams\":["
        var from = 0
        while let at = index(of: needle, in: bytes, from: from) {
            let open = at + needle.utf8.count - 1
            for case let dict as [String: Any] in (json(at: open, in: bytes) as? [Any]) ?? [] {
                if let team = team(from: dict) { found[team.id] = team }
            }
            from = open + 1
        }
        return found.values.sorted { $0.displayName < $1.displayName }
    }

    private static func team(from dict: [String: Any]) -> AthleticsTeam? {
        guard let id = dict["id"] as? String,
              let name = dict["displayName"] as? String,
              let sport = (dict["sport"] as? [String: Any])?["name"] as? String else { return nil }
        return AthleticsTeam(
            id: id,
            displayName: name,
            sport: sport,
            gender: (dict["gender"] as? [String: Any])?["name"] as? String,
            level: (dict["level"] as? [String: Any])?["name"] as? String,
            season: (dict["season"] as? [String: Any])?["name"] as? String,
            hidesGender: dict["hideGender"] as? Bool ?? false
        )
    }

    // MARK: Events

    static func events(in bytes: [UInt8], pageTeam: AthleticsTeam?) -> [AthleticsGame] {
        (array(forKey: "preloadedCurrentAndFutureEvents", in: bytes)
            + array(forKey: "preloadedPastEvents", in: bytes))
            .compactMap { game(from: $0, pageTeam: pageTeam) }
    }

    /// The home page's results: the only place a score is server-rendered.
    static func results(in bytes: [UInt8]) -> [AthleticsGame] {
        let needle = "\"resultsPromise\":\"$@"
        guard let at = index(of: needle, in: bytes) else { return [] }
        var i = at + needle.utf8.count
        var ref = ""
        while i < bytes.count, bytes[i] != UInt8(ascii: "\"") { ref.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
        guard !ref.isEmpty, let line = index(of: "\n\(ref):", in: bytes) else { return [] }
        let list = (json(at: line + ref.utf8.count + 2, in: bytes) as? [Any]) ?? []
        return list.compactMap { ($0 as? [String: Any]).flatMap { game(from: $0, pageTeam: nil) } }
    }

    private static func game(from dict: [String: Any], pageTeam: AthleticsTeam?) -> AthleticsGame? {
        guard let base = dict["baseEvent"] as? [String: Any],
              let startText = base["start"] as? String,
              let start = wallClockDate(startText) else { return nil }
        let game = base["game"] as? [String: Any]
        let id = (base["id"] as? String) ?? (game?["id"] as? String) ?? (dict["id"] as? String)
        guard let id else { return nil }

        let homeSide = game?["homeTeam"] as? [String: Any]
        let awaySide = game?["awayTeam"] as? [String: Any]
        let homeSchool = school(of: homeSide)
        let awaySchool = school(of: awaySide)
        let location = base["location"] as? [String: Any]

        let isHome: Bool
        if let homeSchool, homeSchool.id == laSalleID { isHome = true }
        else if let awaySchool, awaySchool.id == laSalleID { isHome = false }
        else { isHome = ((location?["name"] as? String) ?? "").contains("La Salle") }

        let ourSide = isHome ? homeSide : awaySide
        let team = (dict["team"] as? [String: Any]).flatMap(team(from:))
            ?? ourSide.flatMap(team(from:))
            ?? pageTeam
        guard let team else { return nil }

        let homeScore = game?["homeScore"] as? Int
        let awayScore = game?["awayScore"] as? Int

        var stream: URL?, replay: URL?
        for case let video as [String: Any] in (dict["nfhsVideos"] as? [Any]) ?? [] {
            guard let source = video["sourceUrl"] as? String,
                  let url = URL(string: source.replacingOccurrences(of: "http://", with: "https://")) else { continue }
            switch (video["category"] as? [String: Any])?["id"] as? String {
            case "2": stream = url
            case "3": replay = url
            default: break
            }
        }

        let eventName = (dict["eventName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return AthleticsGame(
            id: id,
            start: start,
            sport: team.sport,
            teamName: team.displayName,
            level: team.level,
            gender: team.gender,
            title: game == nil ? eventName : nil,
            isHome: isHome,
            opponent: isHome ? awaySchool : homeSchool,
            venue: location?["name"] as? String,
            city: location?["city"] as? String,
            isCancelled: base["isCancelled"] as? Bool ?? false,
            isPostponed: base["isPostponed"] as? Bool ?? false,
            ourScore: isHome ? homeScore : awayScore,
            theirScore: isHome ? awayScore : homeScore,
            streamURL: stream,
            replayURL: replay
        )
    }

    private static func school(of side: [String: Any]?) -> AthleticsSchool? {
        guard let dict = (side?["schools"] as? [Any])?.first as? [String: Any],
              let name = (dict["displayOverrideName"] as? String) ?? (dict["name"] as? String) else { return nil }
        return AthleticsSchool(
            id: dict["id"] as? String,
            name: name,
            mascot: (dict["displayOverrideMascot"] as? String) ?? (dict["mascot"] as? String),
            colorHex: dict["primaryColor"] as? String,
            logoURL: (dict["logoUrl"] as? String).flatMap(URL.init(string:))
        )
    }

    private static let wallClock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    /// "2026-12-01T18:30:00.000Z" is 6:30 PM Pacific, not UTC.
    static func wallClockDate(_ text: String) -> Date? {
        wallClock.date(from: String(text.prefix(19)))
    }
}
