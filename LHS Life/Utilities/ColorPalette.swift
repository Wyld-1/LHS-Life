//
//  ColorPalette.swift
//  LHS Life
//
//  10 colors ordered by the rainbow (ROYGBIV + extras).
//  Period colors: crimson, then the rainbow, then rose. See PeriodConfig.
//
//  Add this file to: LHS Life target + LHS Widgets target
//

import Foundation

enum ColorPalette {

    struct PaletteColor: Identifiable, Codable, Hashable {
        let id: Int
        let name: String
        let hex: String

        /// Whether white text reads better on this color than black, by
        /// WCAG contrast. True only for the dark ones.
        var prefersWhiteText: Bool {
            let value = Int(hex.dropFirst(), radix: 16) ?? 0
            func linear(_ channel: Int) -> Double {
                let c = Double(channel) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(value >> 16 & 0xFF)
                + 0.7152 * linear(value >> 8 & 0xFF)
                + 0.0722 * linear(value & 0xFF)
            return 1.05 / (luminance + 0.05) >= (luminance + 0.05) / 0.05
        }
    }

    /// Rainbow-ordered palette.
    static let colors: [PaletteColor] = [
        PaletteColor(id: 0, name: "Crimson",   hex: "#B3202E"),  // Dark red (was Slate, never used)
        PaletteColor(id: 1, name: "Coral",     hex: "#FF6B6B"),  // Red
        PaletteColor(id: 2, name: "Peach",     hex: "#FB923C"),  // Orange
        PaletteColor(id: 3, name: "Gold",      hex: "#F5B800"),  // Yellow
        PaletteColor(id: 4, name: "Mint",      hex: "#34C78A"),  // Green
        PaletteColor(id: 5, name: "Sky",       hex: "#38BDF8"),  // Light blue
        PaletteColor(id: 6, name: "LaSalle Blue", hex: "#3A6FD8"),  // Dark blue
        PaletteColor(id: 7, name: "Lavender",  hex: "#A78BFA"),  // Purple
        PaletteColor(id: 8, name: "Rose",      hex: "#F472B6"),  // Pink
        PaletteColor(id: 9, name: "Teal",      hex: "#2DD4BF"),  // Teal
    ]

    static func color(at index: Int) -> PaletteColor {
        colors[max(0, min(index, colors.count - 1))]
    }
}
