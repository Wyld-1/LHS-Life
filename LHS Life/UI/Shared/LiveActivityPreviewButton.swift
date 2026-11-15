//
//  LiveActivityPreviewButton.swift
//  LHS Life
//
//  "Preview Live Activities" — puts up a frozen sample Live Activity, because
//  most students don't know what one is until they see it. A row in
//  Settings → Lock Screen, the one place it's offered.
//
//  Hidden while a real Live Activity is running (it's already on the Lock
//  Screen) and on a Mac, which has no Lock Screen.
//

import SwiftUI

struct LiveActivityPreviewButton: View {
    @State private var service = LiveActivityService.shared

    static var isAvailable: Bool {
        !ProcessInfo.processInfo.isiOSAppOnMac && !LiveActivityService.shared.isRunning
    }

    var body: some View {
        if Self.isAvailable || service.isPreviewRunning {
            let running = service.isPreviewRunning
            Button {
                HapticEngine.shared.tick()
                if running {
                    Task { await service.endPreview() }
                } else {
                    service.startPreview()
                }
            } label: {
                // No icon of its own: it's Live Activities' follow-on, so its
                // title lines up under that row's. Concrete colors: inside a
                // Button, .primary resolves to the blue tint.
                SettingsLabel(
                    running ? "End Preview" : "Preview Live Activities",
                    icon: nil,
                    titleColor: running ? Color.lsDestructive : Color.primary
                )
            }
        }
    }

    /// Where to look once it's up, or why it didn't start.
    static var hint: String? {
        let service = LiveActivityService.shared
        if let failure = service.previewFailure { return failure }
        guard service.isPreviewRunning else { return nil }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return "Lock your \(device) to see it."
    }
}
