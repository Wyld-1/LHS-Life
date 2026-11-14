//
//  InitialsAvatar.swift
//  LHS Life
//
//  The student's initials in a blue circle — the Settings button. Personal
//  without asking for a photo (this isn't a social app), and the circle with
//  initials is how iOS apps already mark "your account and settings", which a
//  plain person glyph didn't say to everyone.
//

import SwiftUI

struct InitialsAvatar: View {
    let email: String
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().fill(Color.lsBlue)
            if let initials = Self.initials(fromEmail: email) {
                Text(initials)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.lsPrimary, lineWidth: max(1, size / 18)))
        .accessibilityLabel("Settings")
    }

    /// "LL" from a school address, which is first initial, last name, then
    /// the class year's last two digits. The first two letters are the
    /// initials. Nil when there aren't two letters to use — signed out, or an
    /// address in some other form — and the circle shows a person instead.
    static func initials(fromEmail email: String) -> String? {
        let local = email.split(separator: "@").first.map(String.init) ?? ""
        let letters = local.prefix { $0.isLetter }
        guard letters.count >= 2 else { return nil }
        return String(letters.prefix(2)).uppercased()
    }
}
