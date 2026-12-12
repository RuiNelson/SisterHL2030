// SPDX-License-Identifier: GPL-2.0-or-later

import SwiftDuet

/// The application: one window, which shows the driver and changes its settings.
@MainActor
final class AppDelegate: DesktopDelegate {
    /// The window.
    lazy var mainWindow = MainWindow()

    func didFinishLaunching() {
        Desktop.shared.attach(mainWindow)
    }
}

@main
struct SisterHL2030 {
    @MainActor
    static func main() {
        // The app's own preferences, such as whether it looks for driver updates, in its user defaults.
        Desktop.shared.userSettings = UserSettings(appKit: AppKitUserSettingsConfiguration(), win32: nil, linux: nil)
        Desktop.shared.delegate = AppDelegate()
        Desktop.shared.run()
    }
}
