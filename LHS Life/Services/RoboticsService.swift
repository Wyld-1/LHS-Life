//
//  RoboticsService.swift
//  LHS Life
//
//  La Salle's FIRST Tech Challenge team, Lightning Robotics (#20654), as
//  competitions in the Sports tab.
//
//  Source: FTC Scout's public API (api.ftcscout.org/rest/v1, no key), which
//  mirrors FIRST's official event data. Nothing here is fixed to a year:
//  the team's events for the current season come from
//  /teams/20654/events/{season}, so league meets, the league tournament and
//  any wildcard or state championship the team qualifies for appear on their
//  own once FIRST lists the team for them.
//
//  For each event: the event (name, date, venue, live stream), the team's
//  ranking from /events/…/teams (rank, record, how many teams ranked) and
//  its awards. Awards that name a person (Dean's List) are left out: they
//  name students.
//
//  FTC seasons are named for the year they start: 2026 is the 2026–27
//  season, kickoff in September.
//

import Foundation

nonisolated struct RoboticsSeason: Sendable {
    let games: [AthleticsGame]
    let standing: RoboticsStanding?
}

/// "#64 of 184 Washington teams, 49.2 OPR."
nonisolated struct RoboticsStanding: Codable, Hashable, Sendable {
    let rank: Int
    let teams: Int
    let opr: Double
}

nonisolated struct RoboticsService: Sendable {

    static let teamNumber = 20654
    private static let api = URL(string: "https://api.ftcscout.org/rest/v1/")!
    private static let pacific = TimeZone(identifier: "America/Los_Angeles")!

    /// The FTC season a date falls in: August onward is the new season.
    static func season(for date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = pacific
        let c = cal.dateComponents([.year, .month], from: date)
        let year = c.year ?? 2026
        return (c.month ?? 1) >= 8 ? year : year - 1
    }

    /// The season's competitions, and where the team ranks in Washington.
    func fetch(now: Date = Date()) async throws -> RoboticsSeason {
        var season = Self.season(for: now)
        #if DEBUG
        // -roboticsSeason 2025: a finished season, with ranks and awards.
        let pinned = UserDefaults.standard.integer(forKey: "roboticsSeason")
        if pinned > 0 { season = pinned }
        #endif
        let entries: [TeamEvent] = try await get("teams/\(Self.teamNumber)/events/\(season)")
        async let standing = try? standing(season: season)
        let games = await withTaskGroup(of: AthleticsGame?.self) { group in
            for entry in entries {
                group.addTask { try? await self.game(season: season, code: entry.eventCode, now: now) }
            }
            var games: [AthleticsGame] = []
            for await game in group { if let game { games.append(game) } }
            return games.sorted { $0.start < $1.start }
        }
        return RoboticsSeason(games: games, standing: await standing)
    }

    /// The team's place among Washington teams this season, by OPR (FTC
    /// Scout's estimate of the points a team adds to its alliance each
    /// match). FTC Scout answers 404 until the team has played a match.
    private func standing(season: Int) async throws -> RoboticsStanding {
        let stats: QuickStats = try await get("teams/\(Self.teamNumber)/quick-stats?season=\(season)&region=USWA")
        return RoboticsStanding(rank: stats.tot.rank, teams: stats.count, opr: stats.tot.value)
    }

    private func game(season: Int, code: String, now: Date) async throws -> AthleticsGame {
        let event: Event = try await get("events/\(season)/\(code)")
        let day = Self.day(event.start) ?? now

        // Rankings and awards only once the event has started.
        var rank: Int?, field: Int?, record: String?, awards: [String]?
        if now >= day {
            async let teams: [EventTeam] = get("events/\(season)/\(code)/teams")
            async let won: [Award] = get("events/\(season)/\(code)/awards")
            if let teams = try? await teams {
                field = teams.filter { $0.stats?.rank != nil }.count
                if let stats = teams.first(where: { $0.teamNumber == Self.teamNumber })?.stats {
                    rank = stats.rank
                    if let w = stats.wins, let l = stats.losses {
                        record = (stats.ties ?? 0) > 0 ? "\(w)–\(l)–\(stats.ties!)" : "\(w)–\(l)"
                    }
                }
            }
            if let won = try? await won {
                awards = won.filter { $0.teamNumber == Self.teamNumber && $0.personName == nil }
                    .map(Self.awardName)
            }
        }

        return AthleticsGame(
            id: "ftc-\(season)-\(code)",
            // Mid-afternoon, so the day's meet counts as upcoming until it's
            // nearly over. Shown as "All day".
            start: day.addingTimeInterval(14 * 60 * 60),
            sport: "Robotics",
            teamName: "Robotics Team #\(Self.teamNumber)",
            level: nil,
            gender: nil,
            title: event.name,
            isHome: event.city?.lowercased() == "yakima",
            opponent: nil,
            venue: event.venue,
            city: event.city,
            isCancelled: false,
            isPostponed: false,
            ourScore: nil,
            theirScore: nil,
            // FIRST Washington's stream page; the recording usually stays there.
            streamURL: event.liveStreamURL.flatMap(URL.init(string:)),
            replayURL: nil,
            allDay: true,
            rank: rank,
            fieldSize: (field ?? 0) > 0 ? field : nil,
            record: record,
            awards: awards?.isEmpty == false ? awards : nil,
            resultsURL: URL(string: "https://ftcscout.org/events/\(season)/\(code)")
        )
    }

    /// "Inspire" placement 2 → "Inspire Award, 2nd place"; "Winner" → "Winning Alliance".
    static func awardName(_ award: Award) -> String {
        switch award.type {
        case "Winner":   return "Winning Alliance"
        case "Finalist": return "Finalist Alliance"
        default:
            let name = award.type.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            guard let place = award.placement, place > 1 else { return "\(name) Award" }
            let suffix = place == 2 ? "nd" : place == 3 ? "rd" : "th"
            return "\(name) Award, \(place)\(suffix) place"
        }
    }

    /// "2026-10-31" → midnight that day, Pacific.
    private static func day(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = pacific
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(text.prefix(10)))
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: path, relativeTo: Self.api) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - FTC Scout's shapes (only the fields used; the rest change by season)

    struct TeamEvent: Decodable { let eventCode: String }

    struct QuickStats: Decodable {
        struct Stat: Decodable { let value: Double; let rank: Int }
        let tot: Stat
        let count: Int
    }

    struct Event: Decodable {
        let name: String
        let start: String
        let end: String?
        let venue: String?
        let city: String?
        let liveStreamURL: String?
    }

    struct EventTeam: Decodable {
        let teamNumber: Int
        let stats: Stats?
    }

    struct Stats: Decodable {
        let rank: Int?
        let wins: Int?
        let losses: Int?
        let ties: Int?
    }

    struct Award: Decodable {
        let teamNumber: Int
        let type: String
        let placement: Int?
        let personName: String?
    }
}
