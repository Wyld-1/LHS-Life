//
//  SportsTabView.swift
//  LHS Life
//
//  The Sports tab, wired to the athletics site (SportsStore) and the school
//  calendar (student section themes).
//
//  One look: Bold's colors on the Events tab's plates. Every game is a plate
//  in the opponent's color, with the plate's bevel, light and glow, white
//  logo circles, and the gold slant badges (HOME, a countdown, a theme).
//
//  All    the next game, home games pinned, this week's results, then
//         everything upcoming
//  Sport  that sport's home games, previous games, then upcoming games
//
//  Every game opens a detail sheet.
//

import SwiftUI

// MARK: - Tab

struct SportsTabView: View {
    @Environment(CalendarStore.self) private var calendar
    @Environment(UserSettings.self) private var settings
    @State private var store = SportsStore.shared
    @State private var league = LeagueStore.shared
    @State private var sport: String?
    @State private var selected: AthleticsGame?
    @State private var showLeague = false

    var body: some View {
        let now = DebugClock.shared.now
        let games = allGames
        VStack(spacing: 0) {
            // Pinned: the standings stay put while the games scroll under.
            // Tap for the details.
            Button { showLeague = true } label: {
                LeagueStrip(teams: league.teams, leaders: league.leaders)
            }
            .buttonStyle(.plain)
            .padding(.top, LS.sm)
            .padding(.bottom, LS.sm)
            Divider().padding(.horizontal, LS.md)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    let sports = SportsOrder.sports(in: games, now: now)
                    if !sports.isEmpty {
                        SportsFilterBar(sports: sports, selection: $sport)
                    }
                    content(now: now, games: games)
                }
                .padding(.bottom, LS.xxl)
            }
        }
        .background(Color.lsBackground)
        .refreshable {
            async let games: Void = store.refresh()
            async let points: Void = league.refresh()
            _ = await (games, points)
        }
        .task {
            async let games: Void = store.loadIfNeeded()
            async let points: Void = league.loadIfNeeded()
            _ = await (games, points)
        }
        .animation(.lsSnappy, value: sport)
        .sheet(isPresented: $showLeague) {
            LeagueSheet(ranked: league.ranked, yourTeam: yourLeagueTeam)
        }
        // A game tapped in Events: open its details here.
        .onChange(of: store.pendingGameID, initial: true) { _, id in
            guard let id else { return }
            store.pendingGameID = nil
            selected = allGames.first { $0.id == id }
        }
        .sheet(item: $selected) { game in
            GameDetailSheet(
                game: game,
                theme: GameThemeFinder.theme(for: game, in: calendar.events),
                calendarEntry: calendarEntry(for: game),
                now: now
            )
        }
    }

    /// The student's own class, from their graduation year (nil for staff).
    private var yourLeagueTeam: String? {
        PathwaysService.gradeLevel(graduationYear: settings.graduationYear).flatMap(LeagueTeam.id(forGrade:))
    }

    /// The site's games plus the school calendar's athletics entries it
    /// doesn't list.
    private var allGames: [AthleticsGame] {
        store.games + CalendarGames.extras(from: calendar.events, beside: store.games)
    }

    private func calendarEntry(for game: AthleticsGame) -> SchoolEvent? {
        if let id = game.calendarEventID { return calendar.events.first { $0.id == id } }
        return calendar.events.first { GameEventMatcher.game(for: $0, in: store.games)?.id == game.id }
    }

    @ViewBuilder
    private func content(now: Date, games: [AthleticsGame]) -> some View {
        if store.snapshot == nil {
            if store.failed {
                SportsMessage(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't reach the athletics site",
                    detail: "Pull down to try again.",
                    retry: { Task { await store.refresh() } }
                )
            } else {
                SportsMessage(symbol: nil, title: "Loading the schedule…", detail: nil, retry: nil)
            }
        } else {
            let board = SportsBoard(games: games, sport: sport, now: now, events: calendar.events)
            if board.isEmpty {
                SportsMessage(
                    symbol: sport.map(SportSymbol.name(for:)) ?? "sportscourt",
                    title: "Nothing on the schedule",
                    detail: sport.map { "No \($0.lowercased()) games are posted yet." },
                    retry: nil
                )
            } else if let sport {
                SportPage(board: board, sport: sport,
                          standing: sport == "Robotics" ? store.roboticsStanding : nil,
                          onSelect: { selected = $0 })
            } else {
                AllPage(board: board, onSelect: { selected = $0 })
            }
        }
    }
}

// MARK: - Lightning League

/// The standings in the week strip's style: no plate, a small label, then
/// the four classes freshmen to seniors, each name over its points the way a
/// weekday sits over its date. Only the leader is marked: its points sit on
/// the gold slant (the week strip's selected day), every leader's when first
/// place is tied. Opens LeagueSheet.
private struct LeagueStrip: View {
    let teams: [LeagueTeam]
    let leaders: Set<String>

    var body: some View {
        VStack(spacing: LS.sm) {
            HStack(spacing: LS.xs) {
                Text("Lightning League")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                Spacer()
            }
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Color.lsSecondary)
            .padding(.horizontal, LS.md)

            HStack(spacing: 0) {
                ForEach(teams) { team in
                    column(team)
                }
            }
            .padding(.horizontal, LS.sm)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lightning League: " + teams.map { "\($0.name), \($0.points) points" }.joined(separator: ", "))
        .accessibilityHint("Shows the standings")
    }

    private func column(_ team: LeagueTeam) -> some View {
        // Only the leader is marked: the gold slant.
        let leads = leaders.contains(team.id)
        return VStack(spacing: 4) {
            Text(team.name.uppercased())
                .font(.lsLabel)
                .foregroundStyle(team.color)
            Text(team.points.formatted())
                .font(.system(size: 15, weight: leads ? .bold : .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(leads ? .black : Color.lsPrimary)
                .padding(.horizontal, LS.sm + 2)
                .frame(minWidth: 38)
                .frame(height: 30)
                .background {
                    if leads { LSSlant().fill(Color.lsSlash) }
                }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Board

/// Everything a page needs, worked out once per render.
struct SportsBoard {
    let upcoming: [AthleticsGame]
    let results: [AthleticsGame]
    let themes: [String: GameTheme]
    let now: Date

    init(games: [AthleticsGame], sport: String?, now: Date, events: [SchoolEvent]) {
        let pool = sport.map { s in games.filter { $0.sport == s } } ?? games
        let cutoff = SportsBoard.cutoff(now)
        upcoming = pool.filter { $0.start >= cutoff }.sorted { $0.start < $1.start }
        results = pool.filter { $0.start < cutoff && !$0.isCancelled }.sorted { $0.start > $1.start }
        var found: [String: GameTheme] = [:]
        for game in upcoming.prefix(30) {
            if let theme = GameThemeFinder.theme(for: game, in: events) { found[game.id] = theme }
        }
        themes = found
        self.now = now
    }

    /// A game stays "upcoming" for three hours after it starts.
    static func cutoff(_ now: Date) -> Date { now.addingTimeInterval(-3 * 60 * 60) }

    var isEmpty: Bool { upcoming.isEmpty && results.isEmpty }
    var next: AthleticsGame? { upcoming.first { !$0.isCancelled } }
    var homeUpcoming: [AthleticsGame] { upcoming.filter { $0.isHome && !$0.isCancelled } }
    /// Results from the last seven days.
    var thisWeek: [AthleticsGame] {
        let weekAgo = now.addingTimeInterval(-7 * 24 * 60 * 60)
        return results.filter { $0.start >= weekAgo }
    }
    func theme(_ game: AthleticsGame) -> GameTheme? { themes[game.id] }
}

/// The filter chips' order, by season. A sport's season is the span of its
/// own games, so playoff runs, cheer and wrestling (calendar-only, no season
/// label) all work the same way, and the order only changes when a season
/// starts or ends, about three times a year.
///
///   In season   play started (or starts within two weeks) and isn't over:
///               biggest schedule first, so the order holds all season
///   Next up     starts later: soonest first
///   Past        over: most recently finished first
enum SportsOrder {
    /// A season "starts" this long before its first game, so the chip moves
    /// up while practice is on and the first game is close.
    static let leadIn: TimeInterval = 14 * 24 * 60 * 60
    /// And stays in season a few days after its last game.
    static let tail: TimeInterval = 3 * 24 * 60 * 60

    static func sports(in games: [AthleticsGame], now: Date) -> [String] {
        struct Span { var first: Date; var last: Date; var count: Int }
        var spans: [String: Span] = [:]
        for game in games where !game.isCancelled {
            var span = spans[game.sport] ?? Span(first: game.start, last: game.start, count: 0)
            span.first = min(span.first, game.start)
            span.last = max(span.last, game.start)
            span.count += 1
            spans[game.sport] = span
        }
        // Sports whose every game was cancelled still get a chip, at the end.
        for sport in Set(games.map(\.sport)) where spans[sport] == nil {
            spans[sport] = Span(first: .distantPast, last: .distantPast, count: 0)
        }

        func group(_ span: Span) -> Int {
            if now >= span.first.addingTimeInterval(-leadIn) && now <= span.last.addingTimeInterval(tail) { return 0 }
            return span.first > now ? 1 : 2
        }
        return spans.keys.sorted { a, b in
            let x = spans[a]!, y = spans[b]!
            let gx = group(x), gy = group(y)
            if gx != gy { return gx < gy }
            switch gx {
            case 0:  return x.count != y.count ? x.count > y.count : a < b
            case 1:  return x.first != y.first ? x.first < y.first : a < b
            default: return x.last != y.last ? x.last > y.last : a < b
            }
        }
    }
}

// MARK: - Game helpers

extension AthleticsGame {
    static let laSalleBlue = "#2F4C98"

    /// "Riverside Christian School" → "Riverside Christian"
    static func shortName(_ name: String) -> String {
        let suffixes = [" Junior/Senior High School", " Jr./Sr. High School", " Senior High School",
                        " High School", " Secondary School", " School"]
        for suffix in suffixes where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    var opponentName: String { opponent.map { Self.shortName($0.name) } ?? title ?? "TBA" }
    /// A meet has a name instead of an opponent: its side of a card shows
    /// the sport's icon and name.
    var isMeet: Bool { opponent == nil && title != nil }
    var logoSymbol: String? { isMeet ? SportSymbol.name(for: sport) : nil }
    var sideName: String { opponent?.mascot ?? (isMeet ? sport : opponentName) }
    var timeText: String {
        allDay == true ? "All day" : timeTBD == true ? "Time TBD" : SportsDate.time(start)
    }
    /// "#3 of 15": a robotics competition's place, for the result tag.
    var rankLine: String? { rank.map { r in fieldSize.map { "#\(r) OF \($0)" } ?? "#\(r)" } }
    var matchup: String {
        // Calendar titles say where too ("vs Colfax at West Valley"), so keep them.
        if opponent == nil || calendarEventID != nil, let title { return title }
        return (isHome ? "vs " : "at ") + opponentName
    }
    /// "Boys Varsity", from "Boys Varsity Basketball".
    var squad: String {
        let trimmed = teamName.replacingOccurrences(of: sport, with: "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? teamName : trimmed
    }
    /// With no opponent color (meets, calendar entries, TBA, schools the
    /// site has no color for), a deep navy, so the plate still splits from
    /// La Salle's blue.
    static let noOpponentNavy = "#16224A"
    var accent: Color { Color(hex: opponent?.colorHex ?? Self.noOpponentNavy) }
    /// Text on the opponent's color: black on the light ones.
    var onAccent: Color { accent.lsReadableText(in: .dark) }
    var outcome: String? {
        guard let ours = ourScore, let theirs = theirScore else { return nil }
        return ours > theirs ? "W" : ours < theirs ? "L" : "T"
    }
    var scoreLine: String? {
        guard let ours = ourScore, let theirs = theirScore else { return nil }
        return "\(ours)–\(theirs)"
    }
    var status: String? { isCancelled ? "Cancelled" : isPostponed ? "Postponed" : nil }
    var place: String? { [venue, city].compactMap { $0 }.first }
    func isLive(at now: Date) -> Bool {
        guard !isCancelled else { return false }
        if allDay == true {
            // A robotics meet runs the day: 8 AM to 6 PM.
            let day = Calendar.current.startOfDay(for: start)
            return now >= day.addingTimeInterval(8 * 3600) && now < day.addingTimeInterval(18 * 3600)
        }
        return now >= start && now < start.addingTimeInterval(2.5 * 60 * 60)
    }
    func isUpcoming(at now: Date) -> Bool { start >= SportsBoard.cutoff(now) }
}

nonisolated enum SportSymbol {
    static func name(for sport: String) -> String {
        switch sport.lowercased() {
        case "basketball":    return "basketball.fill"
        case "football":      return "football.fill"
        case "volleyball":    return "volleyball.fill"
        case "soccer":        return "soccerball"
        case "baseball":      return "baseball.fill"
        case "softball":      return "figure.softball"
        case "golf":          return "figure.golf"
        case "tennis":        return "tennis.racket"
        case "track":         return "figure.track.and.field"
        case "cross country": return "figure.run"
        case "wrestling":     return "figure.wrestling"
        case "swimming":      return "figure.pool.swim"
        case "cheer":         return "megaphone.fill"
        case "robotics":      return "gearshape.2.fill"
        default:              return "sportscourt.fill"
        }
    }
}

enum SportsDate {
    private static func format(_ date: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
    static func weekday(_ d: Date) -> String { format(d, "EEE").uppercased() }
    static func month(_ d: Date) -> String { format(d, "MMM").uppercased() }
    static func day(_ d: Date) -> String { format(d, "d") }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func long(_ d: Date) -> String { format(d, "EEEEMMMd") }
    static func short(_ d: Date) -> String { format(d, "EEEMMMd") }

    static func countdown(_ d: Date, now: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        switch days {
        case ..<1: return "TODAY"
        case 1:    return "TOMORROW"
        default:   return "IN \(days) DAYS"
        }
    }
}

// MARK: - Plate

/// Bold's color on the Events plate: the opponent's color, with the plate's
/// bevel and light, and a glow in the same color. The sheen is always the
/// dark-mode one, since every team color is a dark surface for it.
private struct ColorPlate: ViewModifier {
    let color: Color
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(color)
                .overlay { LSBlockSheen(cornerRadius: cornerRadius).environment(\.colorScheme, .dark) }
                .lsBlockGlow(color)
        }
    }
}

private extension View {
    func colorPlate(_ color: Color, cornerRadius: CGFloat = 14) -> some View {
        modifier(ColorPlate(color: color, cornerRadius: cornerRadius))
    }
}

/// A game you can tap: the plate lights up under your finger.
private struct GameButton<Label: View>: View {
    let game: AthleticsGame
    let onSelect: (AthleticsGame) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button { onSelect(game) } label: { label() }
            .buttonStyle(LSBlockPressStyle(color: .white, cornerRadius: 14))
    }
}

/// The date's La Salle-blue block, leaning into the opponent's color.
private struct DateBlock: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - 14, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Where the two teams' colors meet on a hero plate.
private struct DiagonalEdge: Shape {
    var closesRight = false
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.58, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.maxY))
        if closesRight {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Small pieces

private struct TeamLogo: View {
    let school: AthleticsSchool?
    var size: CGFloat = 36
    /// Shown instead of "?" when there's no school, for a meet.
    var symbol: String? = nil

    var body: some View {
        Group {
            if school?.id == AthleticsParser.laSalleID {
                Image("lhs-lightning").resizable().scaledToFit()
            } else if let url = school?.logoURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() } else { monogram }
                }
            } else {
                monogram
            }
        }
        .padding(size * 0.14)
        .frame(width: size, height: size)
        .background(.white, in: Circle())
    }

    @ViewBuilder private var monogram: some View {
        if school == nil, let symbol {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(Color(hex: AthleticsGame.laSalleBlue))
        } else {
            Text(school.map { String($0.name.prefix(1)) } ?? "?")
                .font(.system(size: size * 0.45, weight: .black, design: .rounded))
                .foregroundStyle(Color(hex: school?.colorHex ?? AthleticsGame.laSalleBlue))
        }
    }
}

private struct LaSalleLogo: View {
    var size: CGFloat = 36
    var body: some View {
        Image("lhs-lightning").resizable().scaledToFit()
            .padding(size * 0.14)
            .frame(width: size, height: size)
            .background(.white, in: Circle())
    }
}

/// The plate badge: black on a gold slant. HOME, a countdown, a theme, a W.
private struct SlantTag: View {
    let text: String
    var size: CGFloat = 10
    var fill: Color = .lsSlash
    var ink: Color = .black

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .black, design: .rounded))
            .tracking(0.5)
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, size * 0.8)
            .padding(.vertical, size * 0.3)
            .background(fill, in: LSSlant())
    }
}

private struct OutcomeTag: View {
    let outcome: String
    var size: CGFloat = 12
    var body: some View {
        // A win gets the gold; a loss or tie a dark slant.
        SlantTag(text: outcome, size: size,
                 fill: outcome.hasPrefix("W") ? .lsSlash : Color(hex: "#0A0C10"),
                 ink: outcome.hasPrefix("W") ? .black : .white)
    }
}

private struct SportsMessage: View {
    let symbol: String?
    let title: String
    let detail: String?
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: LS.sm) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.lsSecondary)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(title).font(.lsHeadline).foregroundStyle(Color.lsPrimary)
            if let detail { Text(detail).font(.lsBody).foregroundStyle(Color.lsSecondary).multilineTextAlignment(.center) }
            if let retry { Button("Try Again", action: retry).buttonStyle(.bordered).padding(.top, LS.xs) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, LS.xl)
        .padding(.top, LS.xxl)
    }
}

private struct SportsSectionHeader: View {
    let title: String
    /// One of our icons.
    let icon: String

    var body: some View {
        // Settings' mark exactly, beside the title rather than under it: a
        // banner running under the title left the text cramped in the slant.
        HStack(spacing: LS.sm) {
            LSSlantIcon(asset: icon)
            Text(title).font(.lsTitle).foregroundStyle(Color.lsPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, LS.md)
        .padding(.top, LS.lg)
        .padding(.bottom, LS.sm + 2)
    }
}

// MARK: - Filter bar

struct SportsFilterBar: View {
    let sports: [String]
    @Binding var selection: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // One glass container, so the capsules read as one control.
            LSGlassGroup {
                HStack(spacing: LS.sm) {
                    chip(nil, title: "All")
                    ForEach(sports, id: \.self) { chip($0, title: $0) }
                }
            }
            .padding(.horizontal, LS.md)
            .padding(.vertical, LS.sm + 2)
        }
    }

    private func chip(_ value: String?, title: String) -> some View {
        let selected = selection == value
        return Button {
            HapticEngine.shared.tick()
            selection = value
        } label: {
            HStack(spacing: LS.xs + 2) {
                if let value {
                    Image(systemName: SportSymbol.name(for: value)).font(.system(size: 14, weight: .semibold))
                } else {
                    Image("trophy-icon").resizable().renderingMode(.template).scaledToFit().frame(width: 18, height: 18)
                }
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(selected ? .white : Color.lsPrimary)
            .padding(.horizontal, LS.md - 2)
            .frame(height: 36)
            .contentShape(Capsule())
            .modifier(SportChipGlass(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Liquid Glass for a sport chip: clear, or tinted blue when selected.
/// Before iOS 26, the plate capsules.
private struct SportChipGlass: ViewModifier {
    let selected: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(
                selected ? .regular.tint(Color.lsBlue).interactive() : .regular.interactive(),
                in: Capsule()
            )
        } else {
            content.background {
                if selected {
                    Capsule().fill(Color.lsBlue)
                        .overlay { LSBlockSheen(cornerRadius: 18).environment(\.colorScheme, .dark) }
                        .lsBlockGlow(.lsBlue)
                } else {
                    Capsule().fill(Color.lsBlock).overlay { LSBlockSheen(cornerRadius: 18) }
                }
            }
        }
    }
}

// MARK: - Hero

/// The next game: both teams' colors split by a gold diagonal, on a plate.
private struct GameHero: View {
    let game: AthleticsGame
    let theme: GameTheme?
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // A competition has no other side: one navy field, no slash.
                if game.isMeet {
                    Color(hex: AthleticsGame.noOpponentNavy)
                } else {
                    Color(hex: AthleticsGame.laSalleBlue)
                    DiagonalEdge(closesRight: true).fill(game.accent)
                    DiagonalEdge().stroke(Color.lsSlash, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
                VStack(spacing: 0) {
                    HStack(spacing: LS.sm) {
                        Text(game.isMeet ? "NEXT COMPETITION" : "NEXT GAME").font(.system(size: 13, weight: .black, design: .rounded)).tracking(1).foregroundStyle(.white)
                        if game.isHome { SlantTag(text: "HOME") }
                        Spacer()
                        SlantTag(text: SportsDate.countdown(game.start, now: now), size: 11)
                    }
                    Spacer(minLength: LS.sm)
                    if game.isMeet {
                        VStack(spacing: LS.xs + 2) {
                            TeamLogo(school: nil, size: 76, symbol: game.logoSymbol)
                            Text(game.sideName.uppercased())
                                .font(.system(size: 17, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: LS.xs + 2) {
                            LaSalleLogo(size: 76)
                            Text("LIGHTNING").font(.system(size: 17, weight: .black, design: .rounded)).foregroundStyle(.white)
                        }
                        .frame(maxWidth: .infinity)
                        VStack(spacing: LS.xs + 2) {
                            TeamLogo(school: game.opponent, size: 76, symbol: game.logoSymbol)
                            Text(game.sideName.uppercased())
                                .font(.system(size: 17, weight: .black, design: .rounded))
                                .foregroundStyle(game.onAccent)
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    }
                }
                .padding(LS.md)
            }
            .frame(height: 196)
            VStack(spacing: 2) {
                Text("\(SportsDate.long(game.start)) · \(game.timeText)")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text([game.teamName, game.place].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                if let theme {
                    HStack(spacing: LS.xs + 2) {
                        Image("megaphone-icon").resizable().renderingMode(.template).scaledToFit()
                            .frame(width: 15, height: 15).foregroundStyle(Color.lsSlash)
                        Text("STUDENT SECTION").font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(0.5).foregroundStyle(.white.opacity(0.8))
                        SlantTag(text: theme.name.uppercased(), size: 11)
                    }
                    .padding(.top, LS.sm)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, LS.md)
            .padding(.vertical, LS.sm + 4)
            .frame(maxWidth: .infinity)
            .background(Color(hex: "#0A0C10").opacity(0.55))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .colorPlate(game.accent, cornerRadius: 18)
        .overlay {
            LSBlockSheen(cornerRadius: 18).environment(\.colorScheme, .dark).allowsHitTesting(false)
        }
    }
}

// MARK: - Rows

/// One upcoming game: the date's blue block leaning into the opponent's color.
private struct GameRow: View {
    let game: AthleticsGame
    let theme: GameTheme?
    let now: Date

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: -2) {
                Text(SportsDate.month(game.start)).font(.system(size: 11, weight: .black, design: .rounded))
                Text(SportsDate.day(game.start)).font(.system(size: 26, weight: .black, design: .rounded))
                Text(SportsDate.weekday(game.start)).font(.system(size: 10, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(.white)
            .frame(width: 58)
            .padding(.trailing, LS.md)
            TeamLogo(school: game.opponent, size: 40, symbol: game.logoSymbol).padding(.trailing, LS.sm + 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.matchup)
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .strikethrough(game.isCancelled)
                    .lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing: LS.xs + 1) {
                    Image(systemName: SportSymbol.name(for: game.sport)).font(.system(size: 10, weight: .semibold))
                    Text("\(game.squad) · \(game.status ?? game.timeText)")
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                if let theme { SlantTag(text: theme.name.uppercased(), size: 9).padding(.top, 2) }
            }
            .foregroundStyle(game.onAccent)
            Spacer(minLength: LS.xs)
            VStack(alignment: .trailing, spacing: LS.xs + 2) {
                if game.isHome && !game.isCancelled { SlantTag(text: "HOME") }
                if game.streamURL != nil && !game.isCancelled {
                    Image(systemName: game.isLive(at: now) ? "dot.radiowaves.left.and.right" : "play.tv.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(game.onAccent)
                }
            }
            .padding(.trailing, LS.md - 2)
        }
        .frame(minHeight: 78)
        .background(alignment: .leading) {
            DateBlock().fill(Color(hex: AthleticsGame.laSalleBlue)).frame(width: 74)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .colorPlate(game.accent)
        .overlay {
            LSBlockSheen(cornerRadius: 14).environment(\.colorScheme, .dark).allowsHitTesting(false)
        }
        .saturation(game.isCancelled ? 0 : 1)
    }
}

/// One finished game, with its score when the site has posted one.
/// A finished game, as a card in a sideways strip of results.
private struct ResultCard: View {
    let game: AthleticsGame

    var body: some View {
        VStack(alignment: .leading, spacing: LS.xs + 2) {
            HStack {
                TeamLogo(school: game.opponent, size: 34, symbol: game.logoSymbol)
                Spacer()
                // The score where the site posted one, otherwise FINAL.
                // Wins in gold, everything else in black.
                let won = game.outcome == "W" || game.rank == 1
                SlantTag(text: game.scoreLine ?? game.rankLine ?? "FINAL", size: 10,
                         fill: won ? .lsSlash : Color(hex: "#0A0C10"), ink: won ? .black : .white)
            }
            Text(game.matchup).font(.system(size: 15, weight: .black, design: .rounded)).lineLimit(1).minimumScaleFactor(0.75)
            HStack(spacing: LS.xs + 1) {
                Image(systemName: SportSymbol.name(for: game.sport)).font(.system(size: 10, weight: .semibold))
                Text("\(SportsDate.short(game.start)) · \(game.squad)")
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .lineLimit(1)
        }
        .foregroundStyle(game.onAccent)
        .padding(LS.sm + 4)
        .frame(width: 168, alignment: .leading)
        .colorPlate(game.accent)
    }
}

/// Results scroll sideways, newest first.
private struct ResultStrip: View {
    let games: [AthleticsGame]
    let onSelect: (AthleticsGame) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: LS.sm + 2) {
                ForEach(games) { game in
                    GameButton(game: game, onSelect: onSelect) { ResultCard(game: game) }
                }
            }
            .padding(.horizontal, LS.md)
            .padding(.vertical, LS.sm)
        }
    }
}

// MARK: - Pages

private struct AllPage: View {
    let board: SportsBoard
    let onSelect: (AthleticsGame) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let next = board.next {
                GameButton(game: next, onSelect: onSelect) {
                    GameHero(game: next, theme: board.theme(next), now: board.now)
                }
                .padding(.horizontal, LS.md)
                .padding(.top, LS.xs)
            }

            let home = board.homeUpcoming.filter { $0.id != board.next?.id }
            if !home.isEmpty {
                SportsSectionHeader(title: "Home Games", icon: "pinned-icon")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: LS.sm + 2) {
                        ForEach(home.prefix(8)) { game in
                            GameButton(game: game, onSelect: onSelect) {
                                GameRow(game: game, theme: board.theme(game), now: board.now)
                            }
                            .frame(width: 320)
                        }
                    }
                    .padding(.horizontal, LS.md)
                    .padding(.vertical, LS.sm)
                }
            }

            if !board.thisWeek.isEmpty {
                SportsSectionHeader(title: "This Week's Results", icon: AppTab.sports.iconName)
                ResultStrip(games: board.thisWeek, onSelect: onSelect)
            }

            let rest = board.upcoming.filter { $0.id != board.next?.id }
            if !rest.isEmpty {
                SportsSectionHeader(title: "Upcoming", icon: AppTab.events.iconName)
                VStack(spacing: LS.sm + 2) {
                    ForEach(rest) { game in
                        GameButton(game: game, onSelect: onSelect) {
                            GameRow(game: game, theme: board.theme(game), now: board.now)
                        }
                    }
                }
                .padding(.horizontal, LS.md)
            }

            SportsLinks(sport: nil).padding(.top, LS.lg)
        }
    }
}

private struct SportPage: View {
    let board: SportsBoard
    let sport: String
    /// Robotics only: the team's place in Washington this season.
    var standing: RoboticsStanding? = nil
    let onSelect: (AthleticsGame) -> Void

    var body: some View {
        // Cheer, cross country, robotics: competitions, not games.
        let all = board.results + board.upcoming
        let noun = !all.isEmpty && all.allSatisfy(\.isMeet) ? "Competitions" : "Games"
        VStack(alignment: .leading, spacing: 0) {
            if let standing {
                RoboticsStandingCard(standing: standing)
                    .padding(.horizontal, LS.md)
                    .padding(.top, LS.xs)
            }
            if !board.homeUpcoming.isEmpty {
                SportsSectionHeader(title: "Home \(noun)", icon: "pinned-icon")
                list(board.homeUpcoming) { GameRow(game: $0, theme: board.theme($0), now: board.now) }
            }
            if !board.results.isEmpty {
                SportsSectionHeader(title: "Previous \(noun)", icon: AppTab.sports.iconName)
                ResultStrip(games: board.results, onSelect: onSelect)
            }
            if !board.upcoming.isEmpty {
                SportsSectionHeader(title: "Upcoming \(noun)", icon: AppTab.events.iconName)
                list(board.upcoming) { GameRow(game: $0, theme: board.theme($0), now: board.now) }
            }
            SportsLinks(sport: sport).padding(.top, LS.lg)
        }
    }

    private func list<Row: View>(_ games: [AthleticsGame], @ViewBuilder row: @escaping (AthleticsGame) -> Row) -> some View {
        VStack(spacing: LS.sm + 2) {
            ForEach(games) { game in
                GameButton(game: game, onSelect: onSelect) { row(game) }
            }
        }
        .padding(.horizontal, LS.md)
    }
}

// MARK: - Robotics

/// Where the robotics team ranks among every Washington FTC team this
/// season, by OPR: the rank big, the field and OPR beside it.
private struct RoboticsStandingCard: View {
    let standing: RoboticsStanding

    var body: some View {
        VStack(alignment: .leading, spacing: LS.xs) {
            Text("WASHINGTON RANKING")
                .font(.system(size: 11, weight: .black, design: .rounded)).tracking(1)
                .foregroundStyle(Color.lsSecondary)
            HStack(alignment: .firstTextBaseline, spacing: LS.sm) {
                Text("#\(standing.rank)")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.lsPrimary)
                Text("of \(standing.teams) teams")
                    .font(.lsHeadline)
                    .foregroundStyle(Color.lsSecondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(standing.opr.formatted(.number.precision(.fractionLength(1))))
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.lsPrimary)
                    Text("OPR").font(.lsLabel).foregroundStyle(Color.lsSecondary)
                }
            }
            Text("OPR is FTC Scout's estimate of the points a team adds to its alliance each match.")
                .font(.lsCaption)
                .foregroundStyle(Color.lsSecondary)
        }
        .padding(LS.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.lsBlock)
                .overlay { LSBlockSheen(cornerRadius: 16) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Links

private struct SportsLinks: View {
    /// The page's sport, or nil on All. Robotics has its own league and pages.
    let sport: String?

    private var items: [(title: String, icon: String, url: String)] {
        if sport == "Robotics" {
            return [
                ("Season", "calendar", "https://firstwa.org/ftc-competition-info/"),
                ("Team Stats", "chart.bar.fill", "https://ftcscout.org/teams/\(RoboticsService.teamNumber)")
            ]
        }
        return [
            ("Full Schedule", "calendar", "https://www.lasallelightningathletics.com/schedule"),
            ("Standings", "list.number", "https://www.ewacathletics.com/")
        ]
    }

    var body: some View {
        HStack(spacing: LS.sm) {
            ForEach(items, id: \.title) { item in
                if let url = URL(string: item.url) {
                    Link(destination: url) {
                        HStack(spacing: LS.xs + 2) {
                            Image(systemName: item.icon).font(.system(size: 15, weight: .bold))
                            Text(item.title).font(.system(size: 14, weight: .bold, design: .rounded))
                            Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .colorPlate(Color(hex: AthleticsGame.laSalleBlue), cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, LS.md)
    }
}

// MARK: - Detail sheet

private struct GameDetailSheet: View {
    let game: AthleticsGame
    let theme: GameTheme?
    /// The school calendar's entry for this game, if it has one.
    let calendarEntry: SchoolEvent?
    let now: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarUIState.self) private var calendarUI

    private var upcoming: Bool { game.isUpcoming(at: now) }
    private var watchURL: URL? { upcoming ? game.streamURL : (game.replayURL ?? game.streamURL) }
    private var watchTitle: String {
        if game.isLive(at: now) { return "Watch Live" }
        if game.sport == "Robotics" { return upcoming ? "Live Stream" : "Watch the Stream" }
        return upcoming ? "Watch on NFHS Network" : "Watch the Replay"
    }
    /// Played and over: not still to come, and not called off.
    private var completed: Bool { !upcoming && game.status == nil }

    private var completedBanner: some View {
        HStack(spacing: LS.sm) {
            Image(systemName: "flag.checkered").foregroundStyle(Color.lsSlash)
            Text("Completed")
        }
        .font(.lsHeadline)
        .foregroundStyle(Color.lsPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, LS.sm + 2)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.lsBlock)
                .overlay { LSBlockSheen(cornerRadius: 12) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: LS.md) {
                    if completed { completedBanner }
                    header
                    if let status = game.status {
                        Label(status, systemImage: "xmark.octagon.fill")
                            .font(.lsHeadline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, LS.sm + 2)
                            .colorPlate(.lsDestructive, cornerRadius: 12)
                    }
                    if let theme { themeCard(theme) }
                    if game.resultsURL != nil { results }
                    details
                    if let watchURL, !game.isCancelled {
                        Link(destination: watchURL) {
                            Label(watchTitle,
                                  systemImage: game.isLive(at: now) ? "dot.radiowaves.left.and.right" : "play.fill")
                                .font(.lsHeadline)
                                .foregroundStyle(glassInk)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        // Liquid Glass, like Save and Show in Events.
                        .modifier(SaveButtonGlassModifier())
                    }
                    // Side by side, Events on the left; one alone fills the row.
                    HStack(spacing: LS.sm + 2) {
                        if let calendarEntry { showInEvents(calendarEntry) }
                        if upcoming && !game.isCancelled && game.timeTBD != true { SaveGameButton(game: game, theme: theme) }
                    }
                }
                .padding(LS.md)
                .padding(.bottom, LS.lg)
            }
            .background(Color.lsBackground)
            .navigationTitle(game.sport)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Color.lsBlue)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    /// Switches to Events on the game's day, at its school calendar entry.
    /// Only offered when the school posted one: a jump to an empty day
    /// would look like the game was missing.
    private func showInEvents(_ entry: SchoolEvent) -> some View {
        Button {
            dismiss()
            calendarUI.navigateTo(event: entry)
            AppNavigationCoordinator.shared.pendingTab = .events
        } label: {
            Label("Show in Events", image: AppTab.events.iconName)
                .font(.lsHeadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(glassInk)
                .padding(.horizontal, LS.md)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(SaveButtonGlassModifier())
    }

    private var glassInk: Color {
        if #available(iOS 26, *) { return .lsBlue }
        return .white
    }

    /// Both teams on the split plate, with the score once there is one.
    private var header: some View {
        VStack(spacing: LS.sm + 4) {
            HStack(spacing: LS.sm) {
                if game.isHome { SlantTag(text: "HOME") } else { SlantTag(text: "AWAY", fill: Color(hex: "#0A0C10"), ink: .white) }
                Spacer()
                if upcoming {
                    if !game.isCancelled { SlantTag(text: SportsDate.countdown(game.start, now: now), size: 11) }
                } else if let outcome = game.outcome {
                    OutcomeTag(outcome: outcome == "W" ? "WIN" : outcome == "L" ? "LOSS" : "TIE", size: 11)
                } else {
                    // A robotics place, gold for first; otherwise FINAL.
                    let first = game.rank == 1
                    SlantTag(text: game.rankLine ?? "FINAL", size: 11,
                             fill: first ? .lsSlash : Color(hex: "#0A0C10"), ink: first ? .black : .white)
                }
            }
            if game.isMeet {
                // A competition: just the sport, centered. It's La Salle's.
                team(logo: AnyView(TeamLogo(school: nil, size: 84, symbol: game.logoSymbol)),
                     name: game.sideName, score: nil, ink: .white)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    team(logo: AnyView(LaSalleLogo(size: 84)), name: "Lightning", score: game.ourScore, ink: .white)
                    team(logo: AnyView(TeamLogo(school: game.opponent, size: 84, symbol: game.logoSymbol)),
                         name: game.sideName, score: game.theirScore, ink: game.onAccent)
                }
            }
            Text(game.opponent != nil && game.calendarEventID == nil
                 ? "La Salle \(game.isHome ? "vs" : "at") \(game.opponentName)"
                 : game.calendarEventID != nil && game.opponent != nil ? "La Salle \(game.matchup)" : game.matchup)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(.white)
                .padding(.horizontal, LS.md)
                .padding(.vertical, LS.xs + 2)
                .background(Color(hex: "#0A0C10"), in: Capsule())
        }
        .padding(LS.md)
        .background {
            if game.isMeet {
                Color(hex: AthleticsGame.noOpponentNavy)
            } else {
                ZStack {
                    Color(hex: AthleticsGame.laSalleBlue)
                    DiagonalEdge(closesRight: true).fill(game.accent)
                    DiagonalEdge().stroke(Color.lsSlash, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .colorPlate(game.accent, cornerRadius: 20)
        .overlay { LSBlockSheen(cornerRadius: 20).environment(\.colorScheme, .dark).allowsHitTesting(false) }
    }

    private func team(logo: AnyView, name: String, score: Int?, ink: Color) -> some View {
        VStack(spacing: LS.xs + 2) {
            logo
            Text(name.uppercased())
                .font(.system(size: 15, weight: .black, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let score {
                Text("\(score)").font(.system(size: 40, weight: .black, design: .rounded)).monospacedDigit()
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity)
    }

    private func themeCard(_ theme: GameTheme) -> some View {
        VStack(alignment: .leading, spacing: LS.xs + 2) {
            HStack(spacing: LS.sm) {
                Image("megaphone-icon").resizable().renderingMode(.template).scaledToFit()
                    .frame(width: 22, height: 22)
                Text("STUDENT SECTION THEME").font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(0.5)
            }
            Text(theme.name).font(.system(size: 26, weight: .black, design: .rounded))
            if let detail = theme.detail { Text(detail).font(.lsBody) }
        }
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LS.md)
        .colorPlate(.lsSlash, cornerRadius: 16)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            detailRow("calendar", SportsDate.long(game.start), game.timeText)
            Divider().padding(.leading, 44)
            detailRow(SportSymbol.name(for: game.sport), game.teamName, game.isMeet ? (game.isHome ? "At La Salle" : "Away") : (game.isHome ? "Home game" : "Away game"))
            if let venue = game.venue {
                Divider().padding(.leading, 44)
                HStack {
                    detailRow("mappin.and.ellipse", venue, game.city)
                    if let url = mapsURL(venue) {
                        Link(destination: url) {
                            Text("Directions").font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.trailing, LS.md)
                    }
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.lsBlock)
                .overlay { LSBlockSheen(cornerRadius: 16) }
        }
    }

    /// A robotics competition's outcome: the team's place, its record and
    /// any awards, then a link to the full results on FTC Scout.
    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            if completed {
                if let rank = game.rank {
                    detailRow("trophy.fill", "Ranked \(ordinalWord(rank))" + (game.fieldSize.map { " of \($0)" } ?? ""),
                              game.record.map { "\($0) in qualifying matches" })
                } else {
                    detailRow("info.circle", "No ranking for #\(RoboticsService.teamNumber)",
                              "The team didn't play ranked matches here, or results aren't posted yet.")
                }
                ForEach(game.awards ?? [], id: \.self) { award in
                    Divider().padding(.leading, 44)
                    detailRow("rosette", award, nil)
                }
                Divider().padding(.leading, 44)
            }
            if let url = game.resultsURL {
                Link(destination: url) {
                    HStack {
                        detailRow("list.number", completed ? "Full results" : "Teams and schedule", "On FTC Scout")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.lsBlue)
                            .padding(.trailing, LS.md)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.lsBlock)
                .overlay { LSBlockSheen(cornerRadius: 16) }
        }
    }

    private func ordinalWord(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func detailRow(_ symbol: String, _ title: String, _ subtitle: String?) -> some View {
        HStack(spacing: LS.sm + 4) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.lsBlue)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.lsHeadline).foregroundStyle(Color.lsPrimary)
                if let subtitle { Text(subtitle).font(.lsCaption).foregroundStyle(Color.lsSecondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, LS.md - 4)
        .padding(.vertical, LS.sm + 4)
    }

    private func mapsURL(_ venue: String) -> URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [URLQueryItem(name: "q", value: [venue, game.city].compactMap { $0 }.joined(separator: ", "))]
        return parts?.url
    }
}

/// Saves the game to the student's own calendar, two hours long.
private struct SaveGameButton: View {
    let game: AthleticsGame
    let theme: GameTheme?

    private enum SaveState: Equatable { case idle, saving, saved, failed }
    @State private var state: SaveState = .idle

    private var ink: Color {
        if #available(iOS 26, *) { return .lsBlue }
        return .white
    }

    var body: some View {
        Button {
            guard state != .saving && state != .saved else { return }
            Task {
                state = .saving
                let result = await SystemCalendarService.shared.save(
                    title: "\(game.teamName) \(game.matchup)",
                    location: [game.venue, game.city].compactMap { $0 }.joined(separator: ", "),
                    notes: theme.map { "Student section theme: \($0.name)" },
                    start: game.start,
                    end: game.start.addingTimeInterval(2 * 60 * 60)
                )
                switch result {
                case .success:
                    state = .saved
                    HapticEngine.shared.success()
                case .denied, .failed:
                    state = .failed
                    HapticEngine.shared.error()
                }
            }
        } label: {
            HStack(spacing: LS.sm) {
                if state == .saving { ProgressView() } else {
                    Image(systemName: state == .saved ? "checkmark" : state == .failed ? "exclamationmark.triangle" : "calendar.badge.plus")
                }
                Text(state == .saved ? "Saved" : state == .failed ? "Try Again" : "Save")
                    .font(.lsHeadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // Blue on glass; white on the solid blue capsule before iOS 26.
            .foregroundStyle(ink)
            .padding(.horizontal, LS.md)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state == .saving || state == .saved)
        .modifier(SaveButtonGlassModifier())
    }
}
