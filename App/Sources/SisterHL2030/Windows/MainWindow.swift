// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation
import SwiftDuet

/// The app's only window: where the driver stands on this Mac, and the printer's settings.
///
/// It never needs an administrator: the settings go to the printer application over IPP on this Mac, which accepts
/// them from any local user, as its own web page does.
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
        /// Every dithering algorithm this app's encoder knows, with its title and whether it takes a cell: how to
        /// show the driver's `styles`.
        let dithering: [Dithering.Style]
        /// The smallest halftone cell a person can choose.
        let cellMin: Int
        /// The largest.
        let cellMax: Int
        /// The toner and the drum, as the printer last reported them.
        let supplies: [Supply]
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
        cellMin: Dithering.cells.lowerBound,
        cellMax: Dithering.cells.upperBound,
        supplies: [],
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
        refresh()
    }

    /// Closes the window, which ends the app: the page's own close button, since the window has no title bar.
    @Invocable func closeWindow() {
        close()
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

    /// Stores new settings as the printer's defaults. The next page printed uses them.
    ///
    /// - Parameter settings: The settings, all of them.
    @Invocable func apply(settings: PrinterSettings) {
        guard settings.isDrawable else {
            message = ("The mid point must be above 0 % and below the saturation point.", true)
            publish()
            return
        }
        activity = "Saving the settings…"
        publish()
        Task {
            do throws(IPPError) {
                _ = try await client.setAttributes(settings.attributes)
                message = ("The settings are saved. The next page printed uses them.", false)
            } catch {
                message = ("The settings couldn't be saved: \(Self.describe(error)).", true)
            }
            await reload()
        }
    }

    /// What a print style makes of the test image at a halftone cell, drawn now by the driver's encoder, which the
    /// app links: a PNG `data:` URL, 800 × 560 dots, or `nil` for a style the encoder doesn't know.
    ///
    /// - Parameters:
    ///   - style: The style's keyword.
    ///   - cell: The halftone cell, for a style that takes one.
    @Invocable func sample(style: String, cell: Int) -> String? {
        Dithering.sample(style: style, cell: cell)
    }

    /// Prints the ink calibration page with the dithering, halftone cell and toner saving being edited, saved or not,
    /// and no ink levels: see ``CalibrationPage``. They go with the job, as its own, and leave the printer's defaults
    /// alone.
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
                } catch {
                    message = ("The calibration page couldn't be printed: \(Self.describe(error)).", true)
                }
            } else {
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
        } catch {
            settings = nil
            styles = []
            supplies = []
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
            cellMin: Dithering.cells.lowerBound,
            cellMax: Dithering.cells.upperBound,
            supplies: supplies,
            activity: activity,
            message: message?.text,
            failed: message?.failed ?? false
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
