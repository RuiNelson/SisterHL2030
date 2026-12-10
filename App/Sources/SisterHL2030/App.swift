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
        Desktop.shared.delegate = AppDelegate()
        Desktop.shared.run()
    }
}
