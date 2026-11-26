//
//  iPadRootView.swift
//  LHS Life
//
//  The iPad layout: iPadRail down the left, the shared ScheduleHeader across
//  the top of everything else, and the tab's content under that. The header's
//  right side holds the contextual button (cycle in Events, back in the web
//  tabs, a spinner while they load, nothing in Lunch).
//

import SwiftUI
internal import WebKit

struct iPadRootView: View {

    @Environment(CalendarStore.self) private var store
    @Environment(UserSettings.self) private var settings

    @Binding var selectedTab: AppTab
    @Binding var showSettings: Bool
    @Binding var showHomework: Bool
    let isLaunching: Bool
    let launchProgress: Double
    let calendarUI: CalendarUIState
    let lunchState: EmbeddedWebState
    let powerschoolState: EmbeddedWebState
    let schoologyState: EmbeddedWebState

    /// Incremented when the already-selected Map row is tapped again.
    /// Same edge-triggered token the iPhone layout uses.
    @State private var mapResetToken = 0

    private var showBadge: Bool {
        let dayKey = DateFormatter.isoDay.string(from: Date())
        let state = APExamService.examState(
            for: dayKey, events: store.events(on: dayKey), settings: settings
        )
        if case .none = state { return false }
        return !settings.apBadgeCleared
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                iPadRail(
                    selectedTab: $selectedTab,
                    onSameTabTap: { tab in
                        switch tab {
                        case .events:      calendarUI.goToToday()
                        case .powerschool: powerschoolState.reload()
                        case .schoology:   schoologyState.reload()
                        case .lunch:       lunchState.reload()
                        case .map:         mapResetToken += 1
                        default: break
                        }
                    },
                    onSettingsTap: {
                        settings.apBadgeCleared = true
                        showSettings = true
                    },
                    onBellTap: goToToday,
                    showSettingsBadge: showBadge,
                    showMap: settings.showMapTab
                )

                Rectangle()
                    .fill(Color.lsTertiary.opacity(0.3))
                    .frame(width: 0.5)
                    .ignoresSafeArea()

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        ScheduleHeader(
                            // No event in the header: "go home". Same place as
                            // re-tapping the Events tab.
                            onTap: goToToday,
                            onEventTap: { event in
                                withAnimation(.lsSnappy) { selectedTab = .events }
                                calendarUI.navigateTo(event: event)
                            },
                            trailing: { contextualButton }
                        )
                    }
            }
            .background(Color.lsBackground)
            // Homework floats in the corner, out of the rail: one tap from any
            // tab, in the school's blue, like the iPad's first version had.
            .overlay(alignment: .bottomTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    Color.clear
                    if !showHomework {
                        iPadHomeworkFAB {
                            withAnimation(.lsSpring) { showHomework = true }
                        }
                        .keyboardShortcut("n", modifiers: .command)
                        // The same gap from the bottom and right edges of the
                        // screen itself, so it sits in the corner's curve.
                        // Inside the safe area it floated above the home
                        // indicator, off center from the corner. 20 matches
                        // the rail's Settings label from the bottom edge.
                        // Every kind of safe area, not just .container: on an
                        // unfolded iPhone Duo the status column and bottom
                        // edge kept it 107 and 58 points from the corner.
                        .padding(LS.md + LS.xs)
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .ignoresSafeArea(edges: [.bottom, .trailing])
                .allowsHitTesting(!showHomework)
            }

            if showHomework {
                HomeworkPopup(onDismiss: { withAnimation(.lsSpring) { showHomework = false } })
                    .environment(store)
                    .environment(settings)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }

            if isLaunching {
                // Timing lives on the transition, not on the state write in
                // AppTabContainer — same reasoning as PhoneLayout. This is
                // the shared trigger, which is why the fly-in showed up on
                // iPad too despite the layouts having nothing else in common.
                LaunchScreen(progress: launchProgress)
                    .transition(.asymmetric(
                        insertion: .identity,
                        removal: .opacity.animation(.easeInOut(duration: 0.4))
                    ))
                    .zIndex(20)
            }

            // See PhoneLayout — same placement, same reasoning.
            LSConfirmationOverlay()
                .zIndex(30)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        Group {
            switch selectedTab {
            case .events:
                EventsTabView()
                    .environment(calendarUI)
            case .lunch:
                LunchTabView(webState: lunchState)
            case .powerschool:
                PowerSchoolTabView(webState: powerschoolState)
            case .schoology:
                SchoologyTabView(webState: schoologyState)
            case .homework:
                EmptyView()
            case .map:
                MapTabView(resetToken: mapResetToken)
            case .sports:
                SportsTabView()
                    .environment(calendarUI)  // the game sheet's "Show in Events"
            }
        }
    }

    private func goToToday() {
        withAnimation(.lsSnappy) { selectedTab = .events }
        calendarUI.goToToday()
    }

    /// Same slot for the spinner as the back button it stands in for, so the
    /// header keeps its exact shape as a page loads.
    @ViewBuilder
    private var contextualButton: some View {
        if isWebTabLoading {
            LSHeaderCapsule {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(Color.lsPrimary)
                    .frame(width: LS.toolbarButtonWidth, height: LS.toolbarButtonHeight)
            }
        } else if let button = contextualToolbarButton {
            LSHeaderCapsule {
                LSToolbarButton(
                    systemName: button.systemName,
                    enabled: button.enabled,
                    action: button.action
                )
            }
        }
    }

    /// Plain data holder — systemName/enabled/action only.
    struct ToolbarButtonSpec {
        let systemName: String
        var enabled: Bool = true
        let action: () -> Void
    }

    /// True while the selected web tab is mid-navigation — see PhoneHeader
    /// for why the back button becomes the indicator.
    private var isWebTabLoading: Bool {
        switch selectedTab {
        case .powerschool: return powerschoolState.isLoading
        case .schoology:   return schoologyState.isLoading
        case .lunch:       return lunchState.isLoading
        default:           return false
        }
    }

    private var contextualToolbarButton: ToolbarButtonSpec? {
        switch selectedTab {
        case .powerschool:
            return .init(
                systemName: "chevron.left",
                enabled: powerschoolState.canGoBack,
                action: { powerschoolState.webView?.goBack() }
            )
        case .schoology:
            return .init(
                systemName: "chevron.left",
                enabled: schoologyState.canGoBack,
                action: { schoologyState.webView?.goBack() }
            )
        default:
            return nil
        }
    }
}

/// Add Homework on iPad: a LaSalle Blue glass circle in the corner with our
/// own checklist icon in white.
private struct iPadHomeworkFAB: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if #available(iOS 26, *) {
                icon.glassEffect(.regular.interactive().tint(Color.lsBlue), in: Circle())
            } else {
                icon
                    .background { Circle().fill(Color.lsBlue) }
                    .lsTintShadow(Color.lsBlue)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Homework")
    }

    private var icon: some View {
        Image(AppTab.homework.iconName)
            .resizable()
            .renderingMode(.template)
            .scaledToFit()
            .frame(width: 30, height: 30)
            .foregroundStyle(.white)
            .frame(width: 64, height: 64)
    }
}
