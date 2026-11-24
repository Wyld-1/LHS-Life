//
//  LHS-LifeApp.swift
//  LHS Life
//

import SwiftUI
import UserNotifications
import ActivityKit
import BackgroundTasks
import UIKit
import AppIntents
import TipKit

@main
struct LaSalle_ScheduleApp: App {

    // .shared singletons — App Intents read the exact same instances via
    // CalendarStore.shared / RemindersService.shared, no AppDependencyManager
    // registration or timing race, and no more init()-time self-capture
    // workaround needed either.
    @State private var store    = CalendarStore.shared
    @State private var settings = UserSettings.shared

    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // Before anything renders, so every view starts on the fake clock.
        DebugClock.shared.applyLaunchArgument()
        #endif

        // BGProcessingTask handler MUST be registered before first scene connects
        BellTransitionService.register()

        // Register shared singletons with AppDependencyManager so App Intents
        // running in the extension process get the same instances. Without this,
        // each snippet intent gets a fresh, empty CalendarStore — loadAll() then
        // races against Siri's rendering timeout and the content card fails to
        // load. NavigationIntents (openAppWhenRun: true) are unaffected since
        // they run in the main process; the five snippet-returning intents are
        // the ones that need this registration.
        AppDependencyManager.shared.add(dependency: CalendarStore.shared)
        AppDependencyManager.shared.add(dependency: UserSettings.shared)

        // Start iCloud settings sync — pulls remote prefs before first render
        UserSettings.shared.startICloudSync()
        // After the iCloud pull, so a value synced from another device
        // can't land on top of the switch and undo it.
        UserSettings.shared.applyFeatureDefaultsOnce()

        // At most one tip a day, so the Contacts tip comes the day after
        // the Settings tip (see AppTips).
        var tipFrequency = Tips.ConfigurationOption.DisplayFrequency.daily
        #if DEBUG
        // -resetTips YES shows every tip again; -tipsImmediate YES drops the
        // one-a-day wait, for checking how they look.
        if UserDefaults.standard.bool(forKey: "resetTips") {
            try? Tips.resetDatastore()
            UserDefaults.standard.removeObject(forKey: SettingsTip.finishLoggedKey)
        }
        if UserDefaults.standard.bool(forKey: "tipsImmediate") { tipFrequency = .immediate }
        #endif
        try? Tips.configure([.displayFrequency(tipFrequency)])

        Task { @MainActor in HapticEngine.shared.prepare() }
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        NotificationService.registerCategories()
        // No permission prompt here — see requestNotificationsIfNeeded().
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(settings)
                .task {
                    #if DEBUG
                    // -sampleClasses YES: believable class names for
                    // screenshots, written into the real settings.
                    if UserDefaults.standard.bool(forKey: "sampleClasses") {
                        settings.applySampleClassNames()
                    }
                    #endif
                    guard settings.accessApproved else { return }
                    // Covers anyone who signed in before the prompt moved to
                    // sign-in and never answered it. A no-op otherwise.
                    Task { await requestNotificationsIfNeeded() }
                    await store.loadAll()
                    startLiveActivity()
                    #if DEBUG
                    // xcrun simctl launch <device> com.lasalleyakima.lhslife \
                    //     -demoClock "2026-11-23 09:30" -screenshotDemo
                    // Starts the mid-class demo card for marketing screenshots,
                    // from the demo day's real schedule.
                    if ProcessInfo.processInfo.arguments.contains("-screenshotDemo") {
                        let day = DateFormatter.isoDay.string(from: DebugClock.shared.now)
                        LiveActivityService.shared.startScreenshotDemo(
                            schedule: store.bellSchedules[day], settings: settings
                        )
                    }
                    #endif
                }
                .onChange(of: settings.accessApproved) { _, approved in
                    guard approved else { return }
                    Task { await requestNotificationsIfNeeded() }
                    Task {
                        await store.loadAll()
                        startLiveActivity()
                    }
                }
                // Foreground is where the notification-tap confirmation gets
                // resolved. The notification action can fire while the app is
                // backgrounded or not running at all, so the overlay can't be
                // shown from the delegate — it's deferred to here, when there
                // is actually a screen to show it on.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    LiveActivityService.shared.checkSchoolOver()
                    startLiveActivity()
                    resolvePendingConfirmation()
                    guard settings.accessApproved else { return }
                    Task { await store.refreshOnForeground() }
                }
        }
    }

    /// Asks for notification permission right after sign-in, not at launch.
    ///
    /// Prompting at launch put the system alert on top of the email screen,
    /// before a student knew what the app was — and a reflexive Don't Allow
    /// there silently disables every reminder the app sends.
    ///
    /// Runs alongside the first calendar load rather than before it, so the
    /// calendar isn't held up behind an alert. A grant reschedules, because
    /// that load may already have tried to schedule while unauthorized.
    @MainActor
    private func requestNotificationsIfNeeded() async {
        guard await NotificationService.needsAuthorizationPrompt else { return }
        guard await NotificationService.requestAuthorization() else { return }
        await store.rescheduleNotifications()
    }

    @MainActor
    private func startLiveActivity() {
        let dayKey = DateFormatter.isoDay.string(from: Date())
        LiveActivityService.shared.startIfNeeded(
            schedule: store.bellSchedules[dayKey],
            settings: settings
        )
    }

    @MainActor
    private func resolvePendingConfirmation() {
        guard LiveActivityService.shared.pendingStartConfirmation else { return }
        LiveActivityService.shared.pendingStartConfirmation = false

        // Only confirm what actually happened. The Live Activity lives on the
        // Lock Screen, so the user can't verify a claim made here — which
        // makes a wrong "started" worse than saying nothing.
        if LiveActivityService.shared.isRunning {
            ConfirmationState.shared.show("Live Activities started")
        } else {
            ConfirmationState.shared.show(
                LiveActivityService.shared.lastStartFailure ?? "Couldn't start Live Activities",
                style: .warning
            )
        }
    }
}

// MARK: - Notification Delegate

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                 willPresent notification: UNNotification,
                                 withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                 didReceive response: UNNotificationResponse,
                                 withCompletionHandler handler: @escaping () -> Void) {
        // Two ways in, and they must behave identically:
        //   1. The "Show Today's Schedule" action button.
        //   2. Tapping the notification BODY — the default action.
        //
        // Both the abnormal-schedule and the "School starts soon" reminder
        // use this category, and both bodies say "Tap to…", so a plain tap
        // promising action and delivering none was a broken promise. The
        // default action previously fell through and just opened the app.
        let isActionButton =
            response.actionIdentifier == NotificationService.enableLiveActivityActionID
        let isBodyTap =
            response.actionIdentifier == UNNotificationDefaultActionIdentifier &&
            response.notification.request.content.categoryIdentifier
                == NotificationService.abnormalScheduleCategoryID

        if isActionButton || isBodyTap {
            Task { @MainActor in Self.beginLiveActivityFromNotification() }
        }
        handler()
    }

    /// Enables Live Activities for today, attempts the start, and flags the
    /// confirmation for the next foreground.
    @MainActor
    private static func beginLiveActivityFromNotification() {
        UserSettings.shared.enableLiveActivityForToday()
        // Flag first, then attempt the start. Whichever path gets there —
        // this one, or ContentView's .task on a cold launch — the flag is
        // resolved on the next foreground.
        LiveActivityService.shared.pendingStartConfirmation = true

        let dayKey = DateFormatter.isoDay.string(from: Date())
        LiveActivityService.shared.startIfNeeded(
            schedule: CalendarStore.shared.bellSchedules[dayKey],
            settings: UserSettings.shared
        )
    }
}
