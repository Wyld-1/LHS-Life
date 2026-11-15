//
//  PhoneHeader.swift
//  LHS Life
//
//  iPhone-only. Puts the shared ScheduleHeader on top of each tab, with the
//  tab's buttons on its right: the contextual button (back in the web tabs,
//  none elsewhere), then phone, map (if on) and Settings. Events has no
//  button of its own: the month name above the week strip opens the month.
//
//  It's a top safe-area inset, not a floating overlay, so content is laid out
//  below it without anyone hardcoding its height.
//

import SwiftUI
import TipKit

// MARK: - Config

/// The header's actions and state. Passed down from PhoneLayout through
/// AppDock so each tab can build an identical header.
struct PhoneHeaderConfig {
    var canGoBack: Bool = false
    var onBack: () -> Void = {}
    /// True while the CURRENT tab's web view is mid-navigation. Drives the
    /// back button's swap to a spinner — the browser-like signal that
    /// replaced blanking the whole page on every tap.
    var isWebLoading: Bool = false
    var showSettingsBadge: Bool = false
    var onSettings: () -> Void = {}
    var onPhone: () -> Void = {}
    var onMap: () -> Void = {}
    var onHeaderTap: () -> Void = {}
    var onEventTap: (SchoolEvent) -> Void = { _ in }
}

// MARK: - Header Modifier

struct PhoneHeader: ViewModifier {
    @Environment(UserSettings.self) private var settings
    let tab: AppTab
    let config: PhoneHeaderConfig

    /// Back in the web tabs, none elsewhere.
    private var contextualSymbol: String? {
        switch tab {
        case .powerschool, .schoology: return "chevron.left"
        default:                       return nil
        }
    }

    private var contextualEnabled: Bool {
        switch tab {
        case .powerschool, .schoology: return config.canGoBack
        default:                       return true
        }
    }

    private var contextualAction: () -> Void {
        switch tab {
        case .powerschool, .schoology: return config.onBack
        default:                       return {}
        }
    }

    /// Only the wrapped-web tabs swap their contextual button for a spinner.
    /// Events' zoom-out button has nothing to do with page loading.
    private var isWebTab: Bool {
        switch tab {
        case .powerschool, .schoology, .lunch: return true
        default:                               return false
        }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                ScheduleHeader(
                    onTap: config.onHeaderTap,
                    onEventTap: config.onEventTap,
                    trailing: { buttons }
                )
            }
            .animation(.lsFade, value: config.isWebLoading)
    }

    private var buttons: some View {
        LSGlassGroup {
            HStack(spacing: LS.sm) {
                contextualButton

                LSHeaderCapsule {
                    LSToolbarButton(systemName: "phone.fill") {
                        ContactsTip().invalidate(reason: .actionPerformed)
                        config.onPhone()
                    }
                    .accessibilityLabel("Contact")
                    .popoverTip(ContactsTip(), arrowEdge: .top)
                    .tipViewStyle(CompactTipStyle())
                    if settings.showMapTab {
                        LSToolbarButton(image: AppTab.map.iconName, action: config.onMap)
                            .accessibilityLabel("Campus Map")
                    }
                    Button {
                        SettingsTip().invalidate(reason: .actionPerformed)
                        config.onSettings()
                    } label: {
                        InitialsAvatar(email: settings.schoolEmail, size: 32)
                            .overlay(alignment: .topTrailing) {
                                if config.showSettingsBadge {
                                    Circle()
                                        .fill(Color.lsDestructive)
                                        .frame(width: 8, height: 8)
                                        .offset(x: 3, y: -2)
                                }
                            }
                            .frame(width: LS.toolbarButtonWidth, height: LS.toolbarButtonHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Anchored a little left of the avatar's center: right
                    // at the screen's edge there's no room for the arrow
                    // below, and iOS flips the tip out sideways over the
                    // greeting instead.
                    .overlay(alignment: .leading) {
                        Color.clear
                            .frame(width: 1, height: LS.toolbarButtonHeight)
                            .padding(.leading, LS.md)
                            .allowsHitTesting(false)
                            .settingsTip(arrowEdge: .top)
                    }
                }
            }
        }
    }

    /// The back button becomes the loading indicator, in the same slot, so
    /// the header keeps its shape as pages load. Back is the right control to
    /// borrow: it's meaningless mid-navigation anyway.
    @ViewBuilder
    private var contextualButton: some View {
        if isWebTab && config.isWebLoading {
            LSHeaderCapsule {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(Color.lsPrimary)
                    .frame(width: LS.toolbarButtonWidth, height: LS.toolbarButtonHeight)
            }
            .transition(.opacity)
        } else if let contextualSymbol {
            LSHeaderCapsule {
                LSToolbarButton(
                    systemName: contextualSymbol,
                    enabled: contextualEnabled,
                    action: contextualAction
                )
            }
            .transition(.opacity)
        }
    }
}

extension View {
    /// The shared iPhone header, applied per tab.
    func phoneHeader(tab: AppTab, config: PhoneHeaderConfig) -> some View {
        modifier(PhoneHeader(tab: tab, config: config))
    }
}
