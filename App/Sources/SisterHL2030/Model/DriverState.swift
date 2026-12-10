// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// Where the driver stands on this Mac, as the page shows it.
///
/// The app only looks: InstallSisterDrivers.pkg installs the driver, and the app with it, and
/// UninstallSisterDrivers.pkg removes both. Nothing here needs an administrator.
struct DriverState: Codable, Equatable, Sendable {
    /// The version installed in `/Library/Printers/SisterHL2030`, or `nil` when there's none.
    var installedVersion: String?
    /// Whether the printer application answers on its port.
    var daemonRunning: Bool
    /// Whether it has the HL-2030 among its printers. The settings live there, so they need it.
    var printerRegistered: Bool
    /// Whether the running driver has the settings at all: one from before them answers without.
    var settingsSupported: Bool

    /// Nothing known yet.
    static let unknown = DriverState(daemonRunning: false, printerRegistered: false, settingsSupported: false)

    /// The version installed, from the `VERSION` file the installer writes beside the daemon, which anyone may read.
    static func installedVersion() -> String? {
        let url = URL(fileURLWithPath: "/Library/Printers/SisterHL2030/VERSION")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.isEmpty ? nil : line
    }
}
