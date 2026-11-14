//
//  LeagueStore.swift
//  LHS Life
//
//  The Lightning League: four classes competing for points all year. ASB
//  changes the points on the Worker's /league page; the app reads them from
//  /league.json (the app's secret, like /bells) and shows them at the top of
//  the Sports tab.
//
//  No personal data goes either way: the request carries nothing about the
//  student, and the answer is four numbers.
//

import Foundation
import Observation
import SwiftUI

/// One class's team. The class a team belongs to doesn't change year to year.
nonisolated struct LeagueTeam: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let grade: String
    let points: Int

    /// Grade 9–12 → team id.
    static func id(forGrade grade: Int) -> String? {
        switch grade {
        case 9:  return "charge"
        case 10: return "shock"
        case 11: return "voltage"
        case 12: return "flash"
        default: return nil
        }
    }

    /// Before any points are in, or before the Worker answers: all zero.
    static let zero: [LeagueTeam] = [
        LeagueTeam(id: "charge", name: "Charge", grade: "Freshmen", points: 0),
        LeagueTeam(id: "shock", name: "Shock", grade: "Sophomores", points: 0),
        LeagueTeam(id: "voltage", name: "Voltage", grade: "Juniors", points: 0),
        LeagueTeam(id: "flash", name: "Flash", grade: "Seniors", points: 0)
    ]
}

nonisolated struct LeagueStandings: Codable {
    let teams: [LeagueTeam]
    let updated: String?
}

@MainActor
@Observable
final class LeagueStore {

    static let shared = LeagueStore()

    private(set) var teams: [LeagueTeam] = LeagueTeam.zero
    private(set) var hasLoaded = false
    private var lastFetch: Date?
    private var isLoading = false

    private static let cacheURL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("lightning_league.json")

    init() {
        #if DEBUG
        // -leagueSample YES: made-up points, for screenshots before ASB has
        // any. -leagueSample tie: first place tied.
        // -leagueSample tie3: third place tied.
        if let sample = UserDefaults.standard.string(forKey: "leagueSample") {
            let points: [Int] = switch sample {
            case "tie":  [140, 185, 385, 385]
            case "tie3": [185, 185, 385, 380]
            default:     [140, 185, 385, 380]
            }
            teams = zip(LeagueTeam.zero, points).map {
                LeagueTeam(id: $0.id, name: $0.name, grade: $0.grade, points: $1)
            }
            hasLoaded = true
            lastFetch = .distantFuture
            return
        }
        #endif
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cached = try? JSONDecoder().decode(LeagueStandings.self, from: data),
           cached.teams.count == 4 {
            teams = cached.teams
            hasLoaded = true
        }
    }

    /// Standings change a few times a week at most: once every five minutes
    /// is plenty, and pull to refresh always asks.
    func loadIfNeeded() async {
        if let lastFetch, Date().timeIntervalSince(lastFetch) < 5 * 60 { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading, let url = URL(string: AppConstants.workerURL + "/league.json") else { return }
        isLoading = true
        defer { isLoading = false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(AppConstants.workerSecret)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let standings = try? JSONDecoder().decode(LeagueStandings.self, from: data),
              standings.teams.count == 4
        else { return }   // keep what's showing
        teams = standings.teams
        hasLoaded = true
        lastFetch = Date()
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: Self.cacheURL)
        teams = LeagueTeam.zero
        hasLoaded = false
        lastFetch = nil
    }

    /// Every class in first place: more than one when the top is tied, none
    /// before anyone has points.
    var leaders: Set<String> {
        guard let top = teams.map(\.points).max(), top > 0 else { return [] }
        return Set(teams.filter { $0.points == top }.map(\.id))
    }

    /// Most points first; between tied classes the older one comes first, so
    /// a tie for third puts the younger class fourth.
    var ranked: [LeagueTeam] {
        teams.enumerated()
            .sorted { $0.element.points != $1.element.points ? $0.element.points > $1.element.points : $0.offset > $1.offset }
            .map(\.element)
    }
}

extension LeagueTeam {
    var color: Color {
        switch id {
        case "charge":  return Color(hex: "#2FB463")
        case "shock":   return Color(hex: "#2F6FE0")
        case "voltage": return Color(hex: "#8A4FE0")
        default:        return .lsSlash   // flash
        }
    }
}
