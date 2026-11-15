//
//  iPadRail.swift
//  LHS Life
//
//  The always-visible strip down the left of the iPad, top to bottom:
//    Next bell — a fixed slot, so the tabs under it never move
//    Tabs      — Events, Sports, Map (if on), Order, Grades, Schoology
//    Homework  — opens the popup; it isn't a tab, so it's never "selected"
//    Settings  — the student's initials, always at the bottom
//
//  It replaced a NavigationSplitView sidebar that spent a third of the screen
//  on four buttons. A school app has few enough destinations that icons with
//  labels say it all, and the room is better spent on the schedule.
//
//  The next bell lives here because an iPad has no Dynamic Island, and reaching
//  its Lock Screen to see a Live Activity is a chore. Same bell, same short
//  time as the island.
//

import SwiftUI
import TipKit

struct iPadRail: View {

    @Binding var selectedTab: AppTab
    var onSameTabTap: (AppTab) -> Void = { _ in }
    let onHomeworkTap: () -> Void
    let onSettingsTap: () -> Void
    let onBellTap: () -> Void
    let showSettingsBadge: Bool
    /// Mirrors the iPhone tab bar's `settings.showMapTab` gate.
    var showMap: Bool = true

    /// A selected tab's highlight is a square of this size.
    static let cellSize: CGFloat = 80
    /// Below this, a short window starts cutting the cells off, so they stop
    /// shrinking here.
    static let minCellHeight: CGFloat = 56
    static let width: CGFloat = cellSize + LS.sm

    private var tabs: [AppTab] { AppTab.railTabs(showMap: showMap) }

    var body: some View {
        VStack(spacing: LS.xs) {
            RailBell(onTap: onBellTap)
                .padding(.bottom, LS.sm)

            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                RailButton(title: tab.title, isSelected: tab == selectedTab) {
                    if tab == selectedTab { onSameTabTap(tab) }
                    selectedTab = tab
                } icon: {
                    RailTabIcon(tab: tab)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }

            Spacer(minLength: LS.sm)

            RailButton(title: "Homework", isSelected: false, tint: Color.lsBlue, action: onHomeworkTap) {
                // Our own checklist, drawn to match the tab icons above it.
                Image("homework-icon")
                    .resizable()
                    .renderingMode(.template)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: RailTabIcon.assetSize, height: RailTabIcon.assetSize)
            }
            .keyboardShortcut("n", modifiers: .command)

            RailButton(title: "Settings", isSelected: false, fillsCell: false) {
                SettingsTip().invalidate(reason: .actionPerformed)
                onSettingsTap()
            } icon: {
                RailAvatar(showBadge: showSettingsBadge)
            }
            .keyboardShortcut(",", modifiers: .command)
            .settingsTip(arrowEdge: .leading)
        }
        .padding(.top, LS.sm)
        // Measured from the screen's edge, to match the room on either side
        // of the "Settings" label.
        .padding(.bottom, 20)
        .frame(width: Self.width)
        // Ignored so the padding above counts from the true bottom. The home
        // indicator is centered on the screen, so nothing down here hits it.
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color.lsSurface.ignoresSafeArea())
    }
}

// MARK: - Next bell

/// Fixed height whatever it shows, because everything below hangs off it.
private struct RailBell: View {
    @Environment(CalendarStore.self) private var store
    let onTap: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = DebugClock.shared.now
            Button(action: onTap) {
                Group {
                    switch store.nextBell(at: now) {
                    case .today(let date):    bell(date, label: "Next bell")
                    case .tomorrow(let date): bell(date, label: "Tomorrow")
                    case .none:               quiet
                    }
                }
                .frame(width: iPadRail.width, height: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func bell(_ date: Date, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image("bell-icon")
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(Color.lsSecondary)
                    // A little ring whenever the next bell changes: a swing
                    // from the top, since .bounce works only on SF Symbols.
                    .phaseAnimator([0.0, -14, 10, -6, 0], trigger: date) { bell, angle in
                        bell.rotationEffect(.degrees(angle), anchor: .top)
                    } animation: { _ in .easeInOut(duration: 0.12) }
                Text(ScheduleEngine.shortTimeString(date))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.lsPrimary)
                    .monospacedDigit()
            }
            Text(label)
                .font(.lsLabel)
                .foregroundStyle(Color.lsSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(ScheduleEngine.timeString(date))")
    }

    /// No bell to promise: the school's logo holds the slot. Same weight in
    /// the corner, nothing to misread.
    private var quiet: some View {
        Image("lhs-lightning")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 38, height: 38)
            .accessibilityLabel("No bells coming up")
    }
}

// MARK: - Buttons

private struct RailButton<Icon: View>: View {
    let title: String
    let isSelected: Bool
    var tint: Color? = nil
    /// False hugs the content, for a button that's never highlighted.
    var fillsCell = true
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    private var color: Color { isSelected ? Color.lsBlue : (tint ?? Color.lsSecondary) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon().frame(height: 36)
                Text(title)
                    .font(.lsLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(color)
            // Square whenever the window has the height. A short one, like
            // Stage Manager, squeezes the cells so Settings stays on screen.
            .frame(width: iPadRail.cellSize)
            .frame(
                minHeight: fillsCell ? iPadRail.minCellHeight : nil,
                maxHeight: fillsCell ? iPadRail.cellSize : nil
            )
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.lsBlue.opacity(0.14))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RailTabIcon: View {
    let tab: AppTab

    /// Our own icons' size. The rail's cells stay 36 tall (RailButton), so
    /// the icons sit smaller with a little more air instead of shrinking
    /// the rail.
    static let assetSize: CGFloat = 33

    var body: some View {
        if tab.isCustomAsset {
            Image(tab.iconName)
                .resizable()
                .renderingMode(.template)
                .aspectRatio(contentMode: .fit)
                .frame(width: Self.assetSize, height: Self.assetSize)
        } else {
            Image(systemName: tab.iconName)
                .font(.system(size: 24, weight: .medium))
        }
    }
}

private struct RailAvatar: View {
    @Environment(UserSettings.self) private var settings
    let showBadge: Bool

    var body: some View {
        InitialsAvatar(email: settings.schoolEmail, size: 32)
            .accessibilityHidden(true)
            .overlay(alignment: .topTrailing) {
                if showBadge {
                    Circle()
                        .fill(Color.lsDestructive)
                        .frame(width: 8, height: 8)
                        .offset(x: 3, y: -2)
                }
            }
    }
}
