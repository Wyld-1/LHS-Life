//
//  PeriodConfig.swift
//  LaSalle Schedule
//
//  Per-period user configuration: custom name and enabled toggle. Each
//  period's color is fixed by its number.
//  Shared between app and widget targets — no UIKit/SwiftUI imports.
//
//  Add this file to: LaSalle Schedule target + LaSalle Schedule Widgets target
//

import Foundation

/// User-configured settings for a single period slot.
struct PeriodConfig: Identifiable, Codable, Hashable {
    let id: Int              // Period number: 0–8
    var customName: String   // e.g. "Chemistry", "AP Lit"
    var isEnabled: Bool      // Whether this period is part of the student's schedule

    /// Index into ColorPalette.colors, fixed by period number. Colors used to
    /// be picked per period; saved data may still hold a "colorIndex" key,
    /// which decoding now ignores, so everyone sees the same colors.
    var colorIndex: Int { Self.colorIndices[max(0, min(id, Self.colorIndices.count - 1))] }

    /// Display name: custom if set, otherwise "Period N"
    var displayName: String {
        let trimmed = customName.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? (id == 0 ? "Period 0" : "Period \(id)") : trimmed
    }

    /// Color per period, 0–8: crimson, then the rainbow (coral, peach, gold,
    /// mint, sky, LaSalle Blue, lavender), then rose. Every period its own
    /// color, now that they can't be changed; 0 and 8 were both LaSalle Blue,
    /// same as 6. Teal (9) is unused.
    static let colorIndices = [0, 1, 2, 3, 4, 5, 6, 7, 8]

    /// Default configs for all period slots.
    static let defaults: [PeriodConfig] = (0...8).map { n in
        PeriodConfig(
            id: n,
            customName: "",
            isEnabled: !(n == 0 || n == 8)
        )
    }
}
