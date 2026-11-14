//
//  LeagueViews.swift
//  LHS Life
//
//  The Lightning League details sheet, opened from the standings strip at
//  the top of Sports: a podium. First, second and third stand on stepped
//  blocks in their colors (second, first, third, left to right), each block
//  carrying its points; fourth sits on a row underneath.
//
//  Places count distinct scores, so classes can tie for first or second:
//  tied classes stand on blocks of the same height, and tied leaders all wear
//  the crown (the strip gives them all the gold slant). A tie for third is
//  settled by grade, the younger class taking fourth. Everyone but the
//  leaders shows, in red, how far behind the next score up they are.
//

import SwiftUI

struct LeagueSheet: View {
    /// Most points first.
    let ranked: [LeagueTeam]
    let yourTeam: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LeaguePodium(standings: LeagueStanding.make(from: ranked), yourTeam: yourTeam)
                .padding(LS.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.lsBackground)
                .navigationTitle("Lightning League")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .tint(Color.lsBlue)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// A team with its place and how many points it trails the next score up
/// by (nil for the leaders). Places count distinct scores (385, 385, 185,
/// 140 → 1, 1, 2, 3), except that a tie for third goes to the older class
/// and the younger takes fourth.
struct LeagueStanding: Identifiable {
    let team: LeagueTeam
    let place: Int
    let behind: Int?
    /// Fourth only on grade: level on points with third.
    var tiedForThird = false
    var id: String { team.id }

    /// `ranked`: most points first, the older class first within a tie.
    static func make(from ranked: [LeagueTeam]) -> [LeagueStanding] {
        let scores = Array(Set(ranked.map(\.points))).sorted(by: >)
        var standings: [LeagueStanding] = []
        for team in ranked {
            var place = (scores.firstIndex(of: team.points) ?? 0) + 1
            let tiedForThird = place == 3 && standings.contains { $0.place == 3 }
            if tiedForThird { place = 4 }
            // The closest score above this one, skipping anyone tied with it;
            // nothing to make up when fourth is only fourth on grade.
            let above = scores.filter { $0 > team.points }.min()
            standings.append(LeagueStanding(
                team: team, place: place,
                behind: tiedForThird ? nil : above.map { $0 - team.points },
                tiedForThird: tiedForThird
            ))
        }
        return standings
    }
}

private func ordinal(_ n: Int) -> String {
    switch n {
    case 1: return "1ST"
    case 2: return "2ND"
    case 3: return "3RD"
    default: return "\(n)TH"
    }
}

/// "−5", with a real minus sign.
private func deficit(_ points: Int) -> String { "\u{2212}\(points.formatted())" }

private struct LeaguePodium: View {
    let standings: [LeagueStanding]
    let yourTeam: String?

    /// Block height by place, so tied classes stand level.
    private func height(forPlace place: Int) -> CGFloat {
        switch place {
        case 1:  return 150
        case 2:  return 112
        default: return 84
        }
    }

    var body: some View {
        let empty = standings.allSatisfy { $0.team.points == 0 }
        VStack(spacing: LS.md) {
            Spacer(minLength: 0)
            if empty {
                Text("No points yet").font(.lsCaption).foregroundStyle(Color.lsSecondary)
            }
            HStack(alignment: .bottom, spacing: LS.sm) {
                // Second, first, third: the classic podium order.
                ForEach([1, 0, 2], id: \.self) { index in
                    if index < standings.count { step(standings[index]) }
                }
            }
            if let fourth = standings.dropFirst(3).first {
                fourthRow(fourth)
            }
        }
    }

    private func step(_ standing: LeagueStanding) -> some View {
        let team = standing.team
        let yours = team.id == yourTeam
        let crowned = standing.place == 1 && team.points > 0
        return VStack(spacing: 2) {
            Image(systemName: "crown.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.lsSlash)
                .opacity(crowned ? 1 : 0)
                .padding(.bottom, LS.xs)
            Text(team.grade)
                .font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundStyle(yours ? team.color : Color.lsPrimary)
            Text(yours ? "\(team.name) · You" : team.name)
                .font(.lsCaption)
                .foregroundStyle(yours ? team.color : Color.lsSecondary)
                .padding(.bottom, LS.xs + 2)
            // A plate like every other block: rounded all round, so the
            // sheen's bevel follows the edge instead of floating inside it.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(team.color)
                .overlay {
                    LSBlockSheen(cornerRadius: 10).environment(\.colorScheme, .dark)
                }
                .overlay(alignment: .top) {
                    Text(team.points.formatted())
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(team.color.lsReadableText(in: .dark))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, LS.xs)
                        .padding(.top, LS.sm)
                }
                .overlay(alignment: .bottom) {
                    // How far behind the next score up, at the foot of the
                    // block, on a dark pill so the red reads on any color.
                    if let behind = standing.behind {
                        Text(deficit(behind))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color(hex: "#FF6B6B"))
                            .padding(.horizontal, LS.sm)
                            .frame(height: 22)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .padding(.bottom, LS.sm)
                    }
                }
                .frame(height: height(forPlace: standing.place))
                .lsBlockGlow(team.color)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    private func fourthRow(_ standing: LeagueStanding) -> some View {
        let team = standing.team
        let yours = team.id == yourTeam
        return HStack(spacing: LS.sm) {
            Text(ordinal(standing.place))
                .font(.system(size: 13, weight: .black, design: .rounded))
                .foregroundStyle(Color.lsSecondary)
            Circle().fill(team.color).frame(width: 10, height: 10)
            Text(team.grade)
                .font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundStyle(yours ? team.color : Color.lsPrimary)
            Text(yours ? "\(team.name) · You" : team.name)
                .font(.lsCaption)
                .foregroundStyle(yours ? team.color : Color.lsSecondary)
            if let behind = standing.behind {
                Text(deficit(behind)).font(.lsCaption).fontWeight(.bold).foregroundStyle(Color.lsDestructive)
            } else if standing.tiedForThird {
                Text("Tied").font(.lsCaption).foregroundStyle(Color.lsSecondary)
            }
            Spacer()
            Text(team.points.formatted())
                .font(.system(size: 17, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.lsPrimary)
        }
        .lineLimit(1)
        .padding(.horizontal, LS.md)
        .frame(height: 44)
        .background(Color.lsBlock, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
