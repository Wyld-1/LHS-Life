//
//  AppTips.swift
//  LHS Life
//
//  The app's two one-time tips, at most one a day (Tips.configure in
//  LHS-LifeApp), in this order:
//
//  1. Settings, on the avatar: reminder times and class names are the
//     things people don't know they can set.
//  2. Contacts, on the phone button, a day or more after the Settings tip
//     is dealt with. Students were afraid tapping it would start a call. It
//     only opens the Contacts sheet, and every number there asks iOS to
//     confirm before dialing.
//
//  Each goes away for good once closed or once its button is used.
//

import SwiftUI
import TipKit

/// Holds every tip back while something else has the screen, like the
/// holiday icon card, so a tip never lands on top of it.
enum TipGate {
    @Parameter static var isPaused: Bool = false
}

struct SettingsTip: Tip {
    /// Logged once, when this tip is closed or Settings is opened. The
    /// Contacts tip counts a day from it.
    static let finished = Tips.Event(id: "settingsTipFinished")
    /// Whether `finished` has been logged, so it's logged only the once:
    /// the status stream reports "invalidated" again on every launch, and
    /// logging it again would restart the Contacts tip's day. Kept in
    /// UserDefaults: a TipKit @Parameter read false again at launch.
    static let finishLoggedKey = "settingsTipFinishLogged"

    var title: Text { Text("Make It Yours") }
    var message: Text? { Text("Reminder times, class names & more.") }
    // No image: CompactTipStyle(avatarEmail:) draws the Settings button's
    // own initials circle, which an Image can't be.

    var rules: [Rule] {
        #Rule(TipGate.$isPaused) { $0 == false }
    }
}

struct ContactsTip: Tip {
    var title: Text { Text("La Salle Office & Help Lines") }
    var message: Text? { Text("All numbers confirm before dialing.") }
    var image: Image? { Image("phone-icon") }

    var rules: [Rule] {
        #Rule(TipGate.$isPaused) { $0 == false }
        // The day after, not just the next launch. The daily display limit
        // alone doesn't hold this back: a tip that has been shown before
        // skips the limit and could pop up the moment Settings closed.
        // (Separate rules, since every rule must pass; && inside one needs
        // iOS 26.)
        #Rule(SettingsTip.finished) { $0.donations.count > 0 }
        if Self.waitsAMinute {
            #Rule(SettingsTip.finished) { $0.donations.donatedWithin(.minute).count == 0 }
        } else {
            #Rule(SettingsTip.finished) { $0.donations.donatedWithin(.day).count == 0 }
        }
    }

    /// Debug builds launched with -tipsImmediate wait a minute instead of a
    /// day, so the order can be checked in one sitting.
    private static var waitsAMinute: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "tipsImmediate")
        #else
        false
        #endif
    }
}

extension View {
    /// The Settings tip, on whichever button opens Settings (the iPhone
    /// header's avatar, the iPad rail's Settings). However it goes away, X
    /// or opening Settings, the Contacts tip may follow a day later.
    func settingsTip(arrowEdge: Edge) -> some View {
        modifier(SettingsTipModifier(arrowEdge: arrowEdge))
    }
}

private struct SettingsTipModifier: ViewModifier {
    // Read here, beside the button, and handed to the style: the popover's
    // content can't be counted on to see the app's environment.
    @Environment(UserSettings.self) private var settings
    let arrowEdge: Edge

    func body(content: Content) -> some View {
        content
            .popoverTip(SettingsTip(), arrowEdge: arrowEdge)
            .tipViewStyle(CompactTipStyle(avatarEmail: settings.schoolEmail))
            .task {
                for await status in SettingsTip().statusUpdates {
                    let defaults = UserDefaults.standard
                    guard case .invalidated = status,
                          !defaults.bool(forKey: SettingsTip.finishLoggedKey) else { continue }
                    defaults.set(true, forKey: SettingsTip.finishLoggedKey)
                    await SettingsTip.finished.donate()
                }
            }
    }
}

/// TipKit's own layout pins the image to the top and draws it large; this
/// centers a smaller one on the text, in the app's rounded type.
struct CompactTipStyle: TipViewStyle {
    /// When set, leads with the student's initials circle, the Settings
    /// button itself, in place of the tip's image.
    var avatarEmail: String?

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: LS.md) {
            if let avatarEmail {
                InitialsAvatar(email: avatarEmail, size: 30)
                    .accessibilityHidden(true)
            } else {
                // Resizable: the tips use our own icons, which a font size
                // doesn't scale.
                configuration.tip.image?
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .foregroundStyle(Color.lsBlue)
            }
            VStack(alignment: .leading, spacing: 2) {
                configuration.tip.title
                    .font(.lsHeadline)
                    .foregroundStyle(Color.lsPrimary)
                configuration.tip.message?
                    .font(.lsBody)
                    .foregroundStyle(Color.lsSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                configuration.tip.invalidate(reason: .tipClosed)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.lsSecondary)
                    .frame(width: 30, height: 30)
                    .background(Color.lsSecondary.opacity(0.18), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(LS.md)
    }
}

