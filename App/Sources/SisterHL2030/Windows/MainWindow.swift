// SPDX-License-Identifier: GPL-2.0-or-later

import AppKit
import Foundation
import SwiftDuet

/// The app's only window: where the driver stands on this Mac, and the printer's settings.
///
/// It never needs an administrator: the settings go to the printer application over IPP on this Mac, which accepts them
/// from any local user, as its own web page does.
@Exposed("/FrontendSource/src/bridge/MainWindow.ts")
final class MainWindow: Window {
    /// What the page shows.
    struct View: Codable, Equatable {
        /// The driver on this Mac.
        let driver: DriverState
        /// The printer's settings, when the printer application answers with them.
        let settings: PrinterSettings?
        /// The print styles the driver offers, in its order: the `style` keywords to choose from.
        let styles: [String]
        /// Every dithering algorithm this app's encoder knows, with its title and its size setting: how to show the
        /// driver's `styles`.
        let dithering: [Dithering.Style]
        /// The toner and the drum, as the printer last reported them.
        let supplies: [Supply]
        /// Whether other devices can find the printer for AirPrint.
        let airPrint: AirPrintStatus
        /// Whether the app looks for new driver releases on GitHub, and what it found.
        let update: UpdateStatus
        /// What the app is doing, while it does it, such as "Saving the settings…".
        let activity: String?
        /// The outcome of the last action, or why the settings can't be read.
        let message: String?
        /// Whether `message` reports a failure.
        let failed: Bool
    }

    /// What the page shows, which changes as the app learns about the driver and acts on it.
    @Tell var view = View(
        driver: .unknown,
        settings: nil,
        styles: [],
        dithering: Dithering.styles,
        supplies: [],
        airPrint: .unknown,
        update: UpdateStatus(asking: false, enabled: false, checking: false, available: nil, lastChecked: nil, failure: nil),
        activity: "Looking for the driver…",
        message: nil,
        failed: false
    )

    /// The printer application's printer.
    private let client = IPPClient.sister
    /// The driver as last seen.
    private var driver = DriverState.unknown
    /// The settings as last read.
    private var settings: PrinterSettings?
    /// The styles as last read.
    private var styles: [String] = []
    /// The supplies as last read.
    private var supplies: [Supply] = []
    /// The name the driver announces the printer under, as last read: "" for none, `nil` before it answers.
    private var announcedName: String?
    /// Looks for that name on the network, from when the page first shows AirPrint.
    private let airPrintBrowser = AirPrintBrowser()
    /// Looks for new driver releases on GitHub, if the user allows it.
    private let updateChecker = UpdateChecker()
    /// Since when the name has been looked for: Bonjour takes a few seconds to see a new one.
    private var lookingSince = Date()
    /// How long a name may take to show up before the page says it isn't there, in seconds: a `TimeInterval`, not a
    /// `Duration`, which macOS 12 doesn't have.
    private static let airPrintPatience: TimeInterval = 5
    /// What the app is doing now.
    private var activity: String?
    /// The last outcome, and whether it was a failure.
    private var message: (text: String, failed: Bool)?

    override var page: any Page {
        frontendPage("main.html")
    }

    /// Creates the window, in the middle of the screen, and starts looking for the driver.
    ///
    /// The page draws all of it, title bar included: the window has no frame, a fixed size, and the page's toolbar and
    /// sidebar, marked `data-be-drag`, move it.
    init() {
        super.init(
            title: "Sister HL2030",
            size: Size(width: 900, height: 640),
            position: .center,
            configuration: .normal.frameless(true).resizable(false)
        )
        airPrintBrowser.onChange = { [weak self] in
            self?.publish()
        }
        updateChecker.onChange = { [weak self] in
            self?.publish()
        }
        refresh()
        // At most once a day, and only once the user has said yes: until then the page asks.
        updateChecker.checkIfDue()
    }

    /// Closes the window, which ends the app: the page's own close button, since the window has no title bar.
    @Invocable func closeWindow() {
        close()
    }

    /// Puts the window in the Dock: the page's own minimise button, since the window has no title bar.
    @Invocable func minimizeWindow() {
        minimize()
    }

    /// Forgets the last outcome: the page's OK on the dialog that showed it.
    @Invocable func dismissMessage() {
        message = nil
        publish()
    }

    /// Looks at the driver and reads the settings again.
    @Invocable func refresh() {
        message = nil
        Task { await reload() }
    }

    /// Whether the app may look for new driver releases on GitHub, at most once a day when it opens: the answer to the
    /// question the page asks the first time, and the Settings page's switch. Yes looks at once if it's due.
    ///
    /// - Parameter enabled: Whether it may.
    @Invocable func setUpdateChecks(enabled: Bool) {
        updateChecker.setEnabled(enabled)
    }

    /// Looks for a new driver release now, however long since the last look: the Settings page's Check Now.
    @Invocable func checkForUpdates() {
        updateChecker.check()
    }

    /// Opens the page of the new release found, in the browser, where its packages are.
    @Invocable func openRelease() {
        let page = updateChecker.status(installed: DriverState.installedVersion()).available?.url
        // Only GitHub's own pages, whatever its answer said.
        guard let url = page.flatMap(URL.init(string:)), url.scheme == "https", url.host == "github.com" else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Starts looking for the printer on the network, as AirPrint devices do, for the page's AirPrint section. macOS
    /// asks the user the first time whether the app may.
    @Invocable func lookForAirPrint() {
        guard !airPrintBrowser.isLooking else {
            return
        }
        airPrintBrowser.start()
        startLooking()
    }

    /// Stores new settings as the printer's defaults. The next page printed uses them.
    ///
    /// - Parameter settings: The settings, all of them.
    @Invocable func apply(settings: PrinterSettings) {
        guard settings.isDrawable else {
            message = ("The mid point must be above 0 % and below the saturation point.", true)
            publish()
            return
        }
        guard settings.isAirPrintNameValid else {
            message = ("That printer name is too long. Try something shorter.", true)
            publish()
            return
        }
        let attributes = settings.attributes(changing: self.settings)
        activity = "Saving the settings…"
        publish()
        Task {
            do throws(IPPError) {
                _ = try await client.setAttributes(attributes)
                message = ("The settings are saved. The next page printed uses them.", false)
            }
            catch {
                message = ("The settings couldn't be saved: \(Self.describe(error)).", true)
            }
            await reload()
        }
    }

    /// What a print style makes of the test image at a size, drawn now by the driver's encoder, which the app links: a
    /// PNG `data:` URL, 800 × 560 dots, or `nil` for a style the encoder doesn't know.
    ///
    /// - Parameters:
    ///   - style: The style's keyword.
    ///   - size: Its size, for a style with a size setting; ignored otherwise.
    @Invocable func sample(style: String, size: Int) -> String? {
        Dithering.sample(style: style, size: size)
    }

    /// Prints the ink calibration page with the dithering, its size and toner saving being edited, saved or not, and no
    /// ink levels: see ``CalibrationPage``. They go with the job, as its own, and leave the printer's defaults alone.
    ///
    /// - Parameter settings: The settings being edited, all of them.
    @Invocable func printCalibrationPage(settings: PrinterSettings) {
        message = nil
        activity = "Sending the calibration page…"
        publish()
        Task {
            let page = CalibrationPage(
                settings: settings,
                driverVersion: driver.installedVersion,
                date: Date()
            )
            if let png = page.png() {
                do throws(IPPError) {
                    _ = try await client.printJob(
                        name: "Ink calibration",
                        format: "image/png",
                        jobAttributes: CalibrationPage.jobAttributes(settings),
                        document: png
                    )
                    message = ("The calibration page is printing.", false)
                }
                catch {
                    message = ("The calibration page couldn't be printed: \(Self.describe(error)).", true)
                }
            }
            else {
                message = ("The calibration page couldn't be drawn.", true)
            }
            activity = nil
            publish()
        }
    }

    /// Reads the driver's state and the settings, and shows them.
    private func reload() async {
        driver = DriverState.unknown
        driver.installedVersion = DriverState.installedVersion()
        do throws(IPPError) {
            let response = try await client.getAttributes(PrinterSettings.attributeNames + Supply.attributeNames)
            driver.daemonRunning = true
            driver.printerRegistered = true
            // A driver from before the settings, or before one of them, answers without them: showing the defaults
            // would claim settings it doesn't have, such as Atkinson for a Newspaper-style build, and saving would
            // fail. So all of them, or none.
            driver.settingsSupported = PrinterSettings.attributeNames.allSatisfy { response.values($0) != nil }
            settings = driver.settingsSupported ? PrinterSettings(response: response) : nil
            styles = PrinterSettings.styles(in: response)
            supplies = Supply.all(in: response)
            let name = response.values("printer-dns-sd-name")?.first?.text
            if name != announcedName {
                announcedName = name
                startLooking()
            }
        }
        catch {
            settings = nil
            styles = []
            supplies = []
            announcedName = nil
            switch error {
            case .unreachable:
                break
            case .http(404), .status(IPPMessage.notFound, _):
                driver.daemonRunning = true
            case .http, .status, .malformed:
                driver.daemonRunning = true
                if message == nil {
                    message = ("The driver answered, but not with its settings: \(Self.describe(error)).", true)
                }
            }
        }
        activity = nil
        publish()
    }

    /// Shows the state as it is now.
    private func publish() {
        view = View(
            driver: driver,
            settings: settings,
            styles: styles,
            dithering: Dithering.styles,
            supplies: supplies,
            airPrint: airPrintStatus,
            update: updateChecker.status(installed: DriverState.installedVersion()),
            activity: activity,
            message: message?.text,
            failed: message?.failed ?? false
        )
    }

    /// Starts the wait for the name to show up on the network, and shows the page what was found once it is over.
    private func startLooking() {
        lookingSince = Date()
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.airPrintPatience * 1_000_000_000))
            publish()
        }
    }

    /// What the network shows of the printer, from the name the driver announces and the names found.
    private var airPrintStatus: AirPrintStatus {
        guard let name = announcedName else {
            return .unknown
        }
        guard !name.isEmpty else {
            return AirPrintStatus(visibility: .off, name: name)
        }
        if airPrintBrowser.names.contains(name) {
            return AirPrintStatus(visibility: .visible, name: name)
        }
        if airPrintBrowser.denied {
            return AirPrintStatus(visibility: .notAllowed, name: name)
        }
        let waited = Date().timeIntervalSince(lookingSince)
        return AirPrintStatus(
            visibility: !airPrintBrowser.isLooking || waited < Self.airPrintPatience ? .looking : .missing,
            name: name
        )
    }

    /// An IPP failure in a few words.
    private static func describe(_ error: IPPError) -> String {
        switch error {
        case let .unreachable(reason): "the driver isn't answering (\(reason))"
        case let .http(status): "HTTP \(status)"
        case .malformed: "its answer wasn't IPP"
        case let .status(code, text): text ?? String(format: "IPP status 0x%04X", code)
        }
    }
}
